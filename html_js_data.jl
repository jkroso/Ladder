# On-demand CSS and vanilla JS runtime modules for data, formula, chart, and planning components:
# :formula, :sheet, :spreadsheet, :sum, :table, :form, :save, :sparkline, :chart,
# :board, :calendar, :schedule, :day, :timelog

export DATA_CSS, DATA_JS

const CSS_SHEET = raw"""
.ladder-sheet table { width: 100%; border-collapse: collapse; margin: 0; background: var(--ld-surface); border: 1px solid var(--ld-line); border-radius: 8px; overflow: hidden; }
.ladder-sheet td { padding: 6px 10px; border-color: var(--ld-line); vertical-align: middle; }
.ladder-sheet .ld-sh-name { color: var(--ld-dim); width: 28%; font-weight: 500; }
.ladder-sheet .ld-sh-expr { font-family: var(--ld-mono); font-size: 13px; }
.ladder-sheet .ld-sh-expr input { width: 100%; border: 0; background: transparent; font: inherit; color: var(--ld-ink); outline: none; padding: 2px 4px; border-radius: 4px; }
.ladder-sheet .ld-sh-expr input:focus { background: var(--ld-hover); }
.ladder-sheet .ld-sh-val { text-align: right; font-family: var(--ld-mono); font-size: 13px; font-weight: 600; color: var(--ld-accent); white-space: nowrap; }
.ladder-sheet .ld-sh-val.err { color: var(--ld-bad); font-weight: 400; }
.ld-scrub { cursor: ew-resize; border-bottom: 1px dashed var(--ld-accent); color: var(--ld-accent); padding: 0 2px; border-radius: 3px; user-select: none; }
.ld-scrub:hover { background: var(--ld-hover); }
.ladder-sum { font-variant-numeric: tabular-nums; }
.ladder-sum.scrubbable { cursor: ew-resize; border-bottom: 1px dashed var(--ld-accent); padding: 0 2px; border-radius: 3px; }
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

const CSS_TABLE = raw"""
.ladder-table-wrap { overflow-x: auto; border: 1px solid var(--ld-line); border-radius: 0 0 8px 8px; background: var(--ld-surface); }
.ladder-table table { width: 100%; border-collapse: collapse; margin: 0; font-size: 13px; }
.ladder-table caption { padding: 6px 10px; font-size: 12px; color: var(--ld-dim); background: var(--ld-block); border-bottom: 1px solid var(--ld-line); caption-side: top; }
.ladder-table th { cursor: pointer; user-select: none; white-space: nowrap; position: relative; padding-right: 20px; }
.ladder-table th:hover { background: var(--ld-hover); }
.ladder-table th .ld-sort { position: absolute; right: 6px; opacity: 0.45; font-size: 10px; }
.ladder-table th.asc .ld-sort, .ladder-table th.desc .ld-sort { opacity: 1; color: var(--ld-accent); }
.ladder-table tbody tr:hover { background: var(--ld-hover); }
.ladder-table .ld-cols-pop { position: absolute; right: 10px; top: 38px; z-index: 50; background: var(--ld-surface); border: 1px solid var(--ld-line); border-radius: 8px; padding: 8px 10px; box-shadow: 0 6px 18px rgba(0,0,0,0.14); display: none; flex-direction: column; gap: 4px; max-height: 240px; overflow: auto; }
.ladder-table .ld-cols-pop.open { display: flex; }
.ladder-table .ld-cols-pop label { display: flex; align-items: center; gap: 6px; font-size: 12px; cursor: pointer; white-space: nowrap; }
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

const CSS_CHART = raw"""
.ladder-chart .ld-chart-stage { border: 1px solid var(--ld-line); border-radius: 0 0 8px 8px; background: var(--ld-surface); padding: 10px 12px; }
.ladder-chart .ld-chart-stage svg { display: block; width: 100%; height: auto; }
.ladder-chart .ld-legend { display: flex; flex-wrap: wrap; gap: 6px; padding-top: 8px; }
.ladder-chart .ld-leg-item { display: inline-flex; align-items: center; gap: 5px; font-size: 12px; padding: 2px 8px; border-radius: 99px; border: 1px solid var(--ld-line); background: var(--ld-surface); cursor: pointer; user-select: none; }
.ladder-chart .ld-leg-item.off { opacity: 0.4; text-decoration: line-through; }
.ladder-chart .ld-leg-dot { width: 9px; height: 9px; border-radius: 50%; display: inline-block; }
.ladder-chart [data-mark-key] { cursor: pointer; transition: opacity 0.12s; }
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

const CSS_SCHEDULE = raw"""
.ladder-schedule .ld-gantt-wrap { overflow-x: auto; border: 1px solid var(--ld-line); border-radius: 0 0 8px 8px; background: var(--ld-surface); padding: 8px; }
.ladder-schedule .ld-gantt-wrap svg { display: block; min-width: 100%; }
.ladder-schedule .ld-sched-tbl.hidden { display: none; }
.ladder-schedule .ld-bar-edge { cursor: ew-resize; }
"""

const CSS_DAY = raw"""
.ladder-day .ld-day-box { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; padding: 9px 12px; border: 1px solid var(--ld-line); border-radius: 8px; background: var(--ld-surface); }
.ladder-day input[type="range"] { flex: 1; min-width: 140px; accent-color: var(--ld-accent); }
.ladder-day .ld-day-lbl { font-weight: 600; min-width: 150px; }
"""

const CSS_TIMELOG = raw"""
.ladder-timelog .ld-tl-clock { font-family: var(--ld-mono); font-weight: 600; color: var(--ld-accent); min-width: 68px; text-align: right; }
.ladder-timelog table { margin-top: 0; border-radius: 0 0 8px 8px; }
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

const JS_SHEET = raw"""
(() => {
  const L = window.Ladder, F = window.LadderFormula;
  L.register("sheet", (el, data) => {
    if (!data || !Array.isArray(data.rows)) return;
    const rows = data.rows.map(r => Object.assign({}, r));
    const tableName = data.table || el.id;
    const inputs = [];
    const valCells = [];
    const table = el.querySelector("table");
    if (!table) return;
    const trs = Array.from(table.querySelectorAll("tr"));
    rows.forEach((r, idx) => {
      const tr = trs[idx]; if (!tr) return;
      const tds = tr.querySelectorAll("td");
      if (tds.length < 3) return;
      tds[0].className = "ld-sh-name";
      tds[1].className = "ld-sh-expr";
      tds[2].className = "ld-sh-val";
      const inp = document.createElement("input");
      inp.type = "text"; inp.value = r.expr || ""; inp.setAttribute("aria-label", r.name || ("Row " + (idx + 1)));
      tds[1].innerHTML = ""; tds[1].appendChild(inp);
      inputs.push(inp); valCells.push(tds[2]);
      inp.addEventListener("input", () => { r.expr = inp.value; recalc(true); });
      // Drag number horizontally on value cell when expression is a plain number (with optional unit/$)
      const parsed = F.parseUnitNum(r.expr);
      if (parsed) {
        tds[2].classList.add("ld-scrub");
        tds[2].title = "Drag left or right to scrub";
        tds[2].addEventListener("pointerdown", ev => {
          const p = F.parseUnitNum(r.expr); if (!p) return;
          ev.preventDefault();
          const startX = ev.clientX, startV = p.v;
          const step = Math.abs(startV) >= 100 ? 1 : (Math.abs(startV) >= 10 ? 0.5 : 0.1);
          const move = e2 => {
            const dx = Math.round((e2.clientX - startX) / 4);
            const nv = Math.round((startV + dx * step) * 1000) / 1000;
            r.expr = p.prefix ? (p.prefix + nv) : (nv + p.unit);
            inp.value = r.expr;
            recalc(true);
          };
          const up = () => { window.removeEventListener("pointermove", move); window.removeEventListener("pointerup", up); };
          window.addEventListener("pointermove", move);
          window.addEventListener("pointerup", up);
        });
      }
    });
    const recalc = broadcast => {
      const vars = {};
      const varNames = [];
      Object.entries(L.state.vars).forEach(([k, info]) => {
        const id = F.normId(k);
        if (info && info.value !== undefined) { vars[id] = info.value; varNames.push(info.name || k); }
      });
      const outRows = [];
      rows.forEach((r, idx) => {
        const td = valCells[idx]; if (!td) return;
        const raw = (r.expr || "").trim();
        if (!raw) { td.textContent = ""; td.classList.remove("err"); return; }
        const res = F.evalExpr(raw, { vars, varNames });
        if (res.ok && !(typeof res.v === "object" && Number.isNaN(res.v.v))) {
          td.textContent = res.text; td.classList.remove("err");
          r.result = res.text;
          if (r.name) {
            const id = F.normId(r.name);
            vars[id] = res.v;
            varNames.push(r.name);
            if (broadcast) L.setVar(r.name, res.v, res.text, el);
          }
          outRows.push([r.name || String(idx + 1), res.text]);
        } else {
          // Keep original evaluated fallback when Julia-only syntax isn't handled in JS
          if (broadcast) { td.textContent = r.fallback || res.text; td.classList.toggle("err", !r.fallback); }
          if (r.name && r.fallback) {
            const p = F.parseUnitNum(r.fallback);
            if (p) { vars[F.normId(r.name)] = p; varNames.push(r.name); }
          }
          outRows.push([r.name || String(idx + 1), r.fallback || ""]);
        }
      });
      if (broadcast && outRows.length) L.setTable(tableName, outRows, el);
    };
    // Seed initial vars without overwriting Julia's evaluated fallbacks
    rows.forEach(r => {
      if (!r.name || !r.fallback) return;
      const p = F.parseUnitNum(r.fallback);
      if (p) L.setVar(r.name, p, r.fallback, el);
    });
    L.on("var", ev => { if (ev.source !== el) recalc(false); });
  });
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

const JS_SUM = raw"""
(() => {
  const L = window.Ladder, F = window.LadderFormula;
  L.register("sum", el => {
    const expr = el.dataset.expr || "";
    const assign = expr.match(/^\s*([a-zA-Z_][a-zA-Z0-9_ ]*)\s*=\s*(.+)$/);
    const vname = assign ? assign[1].trim() : "";
    let rhs = assign ? assign[2].trim() : expr.trim();
    const initParsed = F.parseUnitNum(rhs);
    if (vname && initParsed) {
      L.setVar(vname, initParsed, el.textContent.trim(), el);
      el.classList.add("scrubbable");
      el.title = "Drag left or right to change " + vname;
      el.addEventListener("pointerdown", ev => {
        const p = F.parseUnitNum(rhs); if (!p) return;
        ev.preventDefault();
        const startX = ev.clientX, startV = p.v;
        const step = Math.abs(startV) >= 100 ? 1 : (Math.abs(startV) >= 10 ? 0.5 : 0.1);
        const move = e2 => {
          const dx = Math.round((e2.clientX - startX) / 4);
          const nv = Math.round((startV + dx * step) * 1000) / 1000;
          rhs = p.prefix ? (p.prefix + nv) : (nv + p.unit);
          const np = { v: nv, prefix: p.prefix, unit: p.unit };
          const text = F.fmt(np);
          el.textContent = text;
          L.setVar(vname, np, text, el);
        };
        const up = () => { window.removeEventListener("pointermove", move); window.removeEventListener("pointerup", up); };
        window.addEventListener("pointermove", move); window.addEventListener("pointerup", up);
      });
    }
    const update = () => {
      const vars = {}, varNames = [];
      Object.entries(L.state.vars).forEach(([k, info]) => {
        if (info && info.value !== undefined) { vars[F.normId(k)] = info.value; varNames.push(info.name || k); }
      });
      const res = F.evalExpr(rhs, { vars, varNames });
      if (res.ok && !(typeof res.v === "object" && Number.isNaN(res.v.v))) {
        el.textContent = res.text;
        if (vname) L.setVar(vname, res.v, res.text, el);
      }
    };
    L.on("var", ev => { if (ev.source !== el) update(); });
  });
})();
"""

const JS_TABLE = raw"""
(() => {
  const L = window.Ladder;
  const parseNum = s => {
    const t = String(s || "").replace(/[\$,%\s]/g, "").replace(/,/g, "");
    return /^[-+]?(?:\d+\.?\d*|\.\d+)$/.test(t) ? parseFloat(t) : NaN;
  };
  L.register("table", (el, data) => {
    const tbl = el.tagName === "TABLE" ? el : el.querySelector("table");
    if (!tbl) return;
    const name = (data && data.name) || tbl.dataset.ladderTable || el.id;
    const headCells = Array.from(tbl.querySelectorAll("thead th"));
    const headers = (data && data.headers) || headCells.map(th => th.textContent.trim());
    let rows = (data && data.rows) || Array.from(tbl.querySelectorAll("tbody tr")).map(tr => Array.from(tr.children).map(td => td.textContent.trim()));
    const numbers = (data && data.numbers) || headers.map((_, c) => rows.some(r => !Number.isNaN(parseNum(r[c]))));
    const visible = headers.map(() => true);
    let sortCol = -1, sortDir = 0, query = "";

    // Build wrapper + toolbar around table without destroying table identity
    const host = el.tagName === "TABLE" ? (() => {
      const w = document.createElement("div"); w.className = "ladder-widget ladder-table";
      tbl.parentNode.insertBefore(w, tbl); w.appendChild(tbl); return w;
    })() : el;
    const bar = document.createElement("div"); bar.className = "ladder-bar";
    const search = document.createElement("input"); search.className = "ladder-input"; search.type = "search"; search.placeholder = "Filter rows…";
    const count = document.createElement("span"); count.style.marginLeft = "auto";
    const colsBtn = document.createElement("button"); colsBtn.className = "ladder-btn"; colsBtn.type = "button"; colsBtn.textContent = "Columns";
    const csvBtn = document.createElement("button"); csvBtn.className = "ladder-btn"; csvBtn.type = "button"; csvBtn.textContent = "CSV";
    const pop = document.createElement("div"); pop.className = "ld-cols-pop";
    headers.forEach((h, c) => {
      const lb = document.createElement("label");
      const cb = document.createElement("input"); cb.type = "checkbox"; cb.checked = true;
      cb.addEventListener("change", () => { visible[c] = cb.checked; render(); });
      lb.append(cb, document.createTextNode(h || ("Col " + (c + 1)))); pop.appendChild(lb);
    });
    colsBtn.addEventListener("click", ev => { ev.stopPropagation(); pop.classList.toggle("open"); });
    document.addEventListener("click", () => pop.classList.remove("open"));
    pop.addEventListener("click", ev => ev.stopPropagation());
    bar.append(search, count, colsBtn, csvBtn);
    const wrap = document.createElement("div"); wrap.className = "ladder-table-wrap";
    tbl.parentNode.insertBefore(bar, tbl);
    tbl.parentNode.insertBefore(pop, tbl);
    tbl.parentNode.insertBefore(wrap, tbl);
    wrap.appendChild(tbl);

    const tbody = tbl.querySelector("tbody") || tbl.appendChild(document.createElement("tbody"));
    const theadRow = tbl.querySelector("thead tr");
    const renderHead = () => {
      if (!theadRow) return;
      theadRow.innerHTML = "";
      headers.forEach((h, c) => {
        if (!visible[c]) return;
        const th = document.createElement("th");
        if (numbers[c]) th.style.textAlign = "right";
        th.textContent = h;
        const arrow = document.createElement("span"); arrow.className = "ld-sort";
        arrow.textContent = sortCol === c ? (sortDir === 1 ? "▲" : "▼") : "⇅";
        if (sortCol === c) th.classList.add(sortDir === 1 ? "asc" : "desc");
        th.appendChild(arrow);
        th.addEventListener("click", () => {
          if (sortCol === c) { sortDir = sortDir === 1 ? -1 : 0; if (sortDir === 0) sortCol = -1; }
          else { sortCol = c; sortDir = 1; }
          render();
        });
        theadRow.appendChild(th);
      });
    };
    const filtered = () => {
      const q = query.trim().toLowerCase();
      let list = q ? rows.filter(r => r.some(cell => String(cell ?? "").toLowerCase().includes(q))) : rows.slice();
      if (sortCol >= 0 && sortDir !== 0) {
        list.sort((a, b) => {
          const av = String(a[sortCol] ?? ""), bv = String(b[sortCol] ?? "");
          const an = parseNum(av), bn = parseNum(bv);
          if (!Number.isNaN(an) && !Number.isNaN(bn)) return (an - bn) * sortDir;
          return av.localeCompare(bv, undefined, { numeric: true, sensitivity: "base" }) * sortDir;
        });
      }
      return list;
    };
    const render = () => {
      renderHead();
      const shown = filtered();
      tbody.innerHTML = "";
      shown.forEach(r => {
        const tr = document.createElement("tr");
        if (r[0]) tr.dataset.markKey = r[0];
        headers.forEach((_, c) => {
          if (!visible[c]) return;
          const td = document.createElement("td");
          if (numbers[c]) td.style.textAlign = "right";
          td.textContent = String(r[c] ?? "");
          tr.appendChild(td);
        });
        tr.addEventListener("mouseenter", () => r[0] && L.setHover(r[0], el));
        tr.addEventListener("mouseleave", () => L.setHover(null, el));
        tbody.appendChild(tr);
      });
      count.textContent = shown.length === rows.length ? (rows.length + " rows") : (shown.length + " of " + rows.length + " rows");
    };
    search.addEventListener("input", () => { query = search.value; render(); });
    csvBtn.addEventListener("click", () => {
      const shown = filtered();
      const escCsv = v => { const s = String(v ?? ""); return /[",\n]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s; };
      const cols = headers.map((_, c) => c).filter(c => visible[c]);
      const lines = [cols.map(c => escCsv(headers[c])).join(",")].concat(shown.map(r => cols.map(c => escCsv(r[c])).join(",")));
      L.download((name || "table").replace(/[^a-zA-Z0-9._-]+/g, "-") + ".csv", lines.join("\n") + "\n", "text/csv;charset=utf-8");
    });
    L.setTable(name, [headers].concat(rows), el);
    L.on("table", ev => {
      if (ev.source === el || ev.key !== L.norm(name)) return;
      if (ev.appended) { rows = rows.concat([ev.appended]); render(); }
      else if (Array.isArray(ev.rows) && ev.rows.length > 1) { rows = ev.rows.slice(1); render(); }
    });
    render();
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

const JS_CHART = raw"""
(() => {
  const L = window.Ladder;
  const KINDS = [
    ["bars", "Bars"], ["stacked", "Stacked"], ["lines", "Lines"], ["area", "Area"],
    ["pie", "Pie"], ["donut", "Donut"], ["scatter", "Scatter"]
  ];
  L.register("chart", (el, data) => {
    if (!data || !Array.isArray(data.series)) return;
    let kind = data.kind || "bars";
    let labels = (data.labels || []).slice();
    let series = data.series.map((s, i) => Object.assign({ on: true, colour: (data.colours && data.colours[i % data.colours.length]) || "#2a78d6" }, s));
    const stage = el.querySelector(".ld-chart-stage");
    if (!stage) return;
    const initialSvg = stage.innerHTML;
    let touched = false;

    const bar = document.createElement("div"); bar.className = "ladder-bar";
    if (data.title) { const st = document.createElement("strong"); st.textContent = data.title; st.style.color = "var(--ld-ink)"; bar.appendChild(st); }
    const sel = document.createElement("select"); sel.className = "ladder-select"; sel.style.marginLeft = "auto";
    KINDS.forEach(([k, lbl]) => { const o = document.createElement("option"); o.value = k; o.textContent = lbl; if (k === kind) o.selected = true; sel.appendChild(o); });
    if (!KINDS.some(([k]) => k === kind)) { const o = document.createElement("option"); o.value = kind; o.textContent = kind; o.selected = true; sel.prepend(o); }
    sel.addEventListener("change", () => { kind = sel.value; touched = true; render(); });
    bar.appendChild(sel);
    el.insertBefore(bar, stage);

    const legend = document.createElement("div"); legend.className = "ld-legend";
    stage.after(legend);
    const fmt = v => (data.before || "") + (Number.isInteger(v) ? v.toLocaleString() : (Math.round(v * 100) / 100).toLocaleString()) + (data.after || "");
    const drawLegend = () => {
      legend.innerHTML = "";
      if (series.length <= 1) { legend.style.display = "none"; return; }
      legend.style.display = "flex";
      series.forEach(s => {
        const b = document.createElement("button"); b.type = "button"; b.className = "ld-leg-item" + (s.on ? "" : " off");
        b.innerHTML = '<span class="ld-leg-dot" style="background:' + L.esc(s.colour) + '"></span>' + L.esc(s.name);
        b.addEventListener("click", () => {
          const activeCount = series.filter(x => x.on).length;
          if (s.on && activeCount <= 1) return;
          s.on = !s.on; touched = true; render();
        });
        legend.appendChild(b);
      });
    };

    const bindMarks = () => {
      stage.querySelectorAll("[data-tip]").forEach(m => {
        m.addEventListener("mousemove", ev => { L.tip(m.dataset.tip, ev.clientX, ev.clientY); if (m.dataset.markKey) L.setHover(m.dataset.markKey, el); });
        m.addEventListener("mouseleave", () => { L.hideTip(); L.setHover(null, el); });
      });
    };

    const renderSvg = () => {
      const active = series.filter(s => s.on);
      const W = 720, H = 300, pad = { l: 56, r: 20, t: 18, b: 42 };
      const pw = W - pad.l - pad.r, ph = H - pad.t - pad.b;
      const n = labels.length;
      if (!n || !active.length) return "<p style='color:var(--ld-dim)'>No data to display.</p>";
      let parts = [];
      if (kind === "pie" || kind === "donut") {
        const s0 = active[0];
        const total = s0.values.reduce((a, b) => a + Math.max(0, Number(b) || 0), 0) || 1;
        const cx = W / 2, cy = H / 2, R = Math.min(pw, ph) * 0.44, rIn = kind === "donut" ? R * 0.54 : 0;
        let ang = -Math.PI / 2;
        s0.values.forEach((raw, i) => {
          const v = Math.max(0, Number(raw) || 0); if (!v) return;
          const da = (v / total) * Math.PI * 2, a2 = ang + da;
          const x1 = cx + R * Math.cos(ang), y1 = cy + R * Math.sin(ang);
          const x2 = cx + R * Math.cos(a2), y2 = cy + R * Math.sin(a2);
          const large = da > Math.PI ? 1 : 0;
          let d;
          if (rIn > 0) {
            const ix1 = cx + rIn * Math.cos(a2), iy1 = cy + rIn * Math.sin(a2);
            const ix2 = cx + rIn * Math.cos(ang), iy2 = cy + rIn * Math.sin(ang);
            d = "M" + x1 + "," + y1 + " A" + R + "," + R + " 0 " + large + " 1 " + x2 + "," + y2 + " L" + ix1 + "," + iy1 + " A" + rIn + "," + rIn + " 0 " + large + " 0 " + ix2 + "," + iy2 + " Z";
          } else {
            d = "M" + cx + "," + cy + " L" + x1 + "," + y1 + " A" + R + "," + R + " 0 " + large + " 1 " + x2 + "," + y2 + " Z";
          }
          const col = (data.colours && data.colours[i % data.colours.length]) || s0.colour;
          const pct = Math.round(v / total * 1000) / 10;
          const tip = "<strong>" + L.esc(labels[i]) + "</strong>: " + L.esc(fmt(v)) + " (" + pct + "%)";
          parts.push('<path d="' + d + '" fill="' + col + '" stroke="var(--ld-surface)" stroke-width="1.5" data-mark-key="' + L.esc(labels[i]) + '" data-tip="' + L.esc(tip) + '"/>');
          ang = a2;
        });
        return '<svg viewBox="0 0 ' + W + ' ' + H + '">' + parts.join("") + "</svg>";
      }
      // Cartesian charts: bars, stacked, lines, area, scatter
      let maxV = 0, minV = 0;
      if (kind === "stacked") {
        for (let i = 0; i < n; i++) {
          const sum = active.reduce((a, s) => a + Math.max(0, Number(s.values[i]) || 0), 0);
          if (sum > maxV) maxV = sum;
        }
      } else {
        active.forEach(s => s.values.forEach(v => { const x = Number(v); if (Number.isFinite(x)) { if (x > maxV) maxV = x; if (x < minV) minV = x; } }));
      }
      if (maxV === minV) maxV = minV + 1;
      const yOf = v => pad.t + ph * (1 - (v - minV) / (maxV - minV));
      const y0 = yOf(Math.max(minV, 0));
      for (let g = 0; g <= 4; g++) {
        const val = minV + (maxV - minV) * (g / 4), yy = yOf(val);
        parts.push('<line x1="' + pad.l + '" y1="' + yy + '" x2="' + (W - pad.r) + '" y2="' + yy + '" stroke="var(--ld-line)" stroke-dasharray="2 3"/>');
        parts.push('<text x="' + (pad.l - 8) + '" y="' + (yy + 4) + '" text-anchor="end" font-size="11" fill="var(--ld-dim)">' + L.esc(fmt(val)) + "</text>");
      }
      const step = pw / n;
      labels.forEach((lbl, i) => {
        if (n > 14 && i % Math.ceil(n / 12) !== 0) return;
        const xx = pad.l + step * (i + 0.5);
        parts.push('<text x="' + xx + '" y="' + (H - 12) + '" text-anchor="middle" font-size="11" fill="var(--ld-dim)">' + L.esc(lbl.slice(0, 14)) + "</text>");
      });
      if (kind === "bars" || kind === "stacked") {
        const gw = step * 0.72, bw = kind === "stacked" ? gw : gw / active.length;
        for (let i = 0; i < n; i++) {
          let stackY = 0;
          active.forEach((s, si) => {
            const v = Number(s.values[i]); if (!Number.isFinite(v)) return;
            const bx = pad.l + step * i + (step - gw) / 2 + (kind === "stacked" ? 0 : si * bw);
            const top = kind === "stacked" ? yOf(stackY + Math.max(0, v)) : yOf(Math.max(0, v));
            const bot = kind === "stacked" ? yOf(stackY) : yOf(Math.min(0, v));
            if (kind === "stacked") stackY += Math.max(0, v);
            const h = Math.max(1, Math.abs(bot - top));
            const tip = "<strong>" + L.esc(labels[i]) + "</strong> · " + L.esc(s.name) + ": " + L.esc(fmt(v));
            parts.push('<rect x="' + bx + '" y="' + Math.min(top, bot) + '" width="' + Math.max(2, bw - 2) + '" height="' + h + '" rx="3" fill="' + s.colour + '" data-mark-key="' + L.esc(labels[i]) + '" data-tip="' + L.esc(tip) + '"/>');
          });
        }
      } else {
        active.forEach(s => {
          const pts = [];
          s.values.forEach((raw, i) => {
            const v = Number(raw); if (!Number.isFinite(v)) return;
            pts.push([pad.l + step * (i + 0.5), yOf(v), v, i]);
          });
          if (kind === "area" && pts.length > 1) {
            const d = "M" + pts[0][0] + "," + y0 + " " + pts.map(p => "L" + p[0] + "," + p[1]).join(" ") + " L" + pts[pts.length - 1][0] + "," + y0 + " Z";
            parts.push('<path d="' + d + '" fill="' + s.colour + '" fill-opacity="0.18"/>');
          }
          if ((kind === "lines" || kind === "area") && pts.length > 1) {
            parts.push('<polyline fill="none" stroke="' + s.colour + '" stroke-width="2.2" points="' + pts.map(p => p[0] + "," + p[1]).join(" ") + '"/>');
          }
          pts.forEach(([x, y, v, i]) => {
            const tip = "<strong>" + L.esc(labels[i]) + "</strong> · " + L.esc(s.name) + ": " + L.esc(fmt(v));
            parts.push('<circle cx="' + x + '" cy="' + y + '" r="' + (kind === "scatter" ? 5 : 4) + '" fill="' + s.colour + '" stroke="var(--ld-surface)" stroke-width="1.5" data-mark-key="' + L.esc(labels[i]) + '" data-tip="' + L.esc(tip) + '"/>');
          });
        });
      }
      return '<svg viewBox="0 0 ' + W + ' ' + H + '">' + parts.join("") + "</svg>";
    };

    const render = () => {
      drawLegend();
      if (touched) stage.innerHTML = renderSvg();
      else {
        // Attach tooltips even on the initial server-rendered SVG by switching to interactive SVG on first hover/interact if needed
        stage.innerHTML = renderSvg();
      }
      bindMarks();
    };
    // Keep server-rendered SVG for exotic kinds (heatmap/waffle/slope/sparkline/treemap) until user switches kind
    if (["bars", "stacked", "lines", "area", "pie", "donut", "scatter"].includes(kind)) render();
    else { drawLegend(); stage.innerHTML = initialSvg; }

    // Subscribe to upstream table updates (e.g., from forms or spreadsheets)
    if (data.source) {
      L.on("table", ev => {
        if (ev.key !== L.norm(data.source) || !Array.isArray(ev.rows) || ev.rows.length < 2) return;
        const head = ev.rows[0], body = ev.rows.slice(1);
        labels = body.map(r => String(r[0] ?? ""));
        series.forEach(s => {
          const ci = head.findIndex(h => L.norm(h) === L.norm(s.name));
          if (ci >= 0) s.values = body.map(r => parseFloat(String(r[ci] ?? "").replace(/[^0-9eE.+-]/g, "")) || 0);
        });
        touched = true;
        render();
      });
    }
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

const JS_SCHEDULE = raw"""
(() => {
  const L = window.Ladder;
  const parseIso = s => { const p = s.split("-").map(Number); return new Date(p[0], p[1] - 1, p[2]); };
  const addWorkDays = (d, n) => {
    const out = new Date(d); let left = Math.max(0, n - 1);
    while (out.getDay() === 0 || out.getDay() === 6) out.setDate(out.getDate() + 1);
    while (left > 0) { out.setDate(out.getDate() + 1); if (out.getDay() !== 0 && out.getDay() !== 6) left--; }
    return out;
  };
  const nextWorkDay = d => { const o = new Date(d); o.setDate(o.getDate() + 1); while (o.getDay() === 0 || o.getDay() === 6) o.setDate(o.getDate() + 1); return o; };
  const fmtShort = d => d.toLocaleDateString(undefined, { weekday: "short", day: "numeric", month: "short" });
  const dayDiff = (a, b) => Math.round((b - a) / 86400000);

  L.register("schedule", (el, data) => {
    if (!data || !Array.isArray(data.tasks) || !data.tasks.length) return;
    const tasks = data.tasks.map(t => ({
      name: t.name, start: parseIso(t.start), finish: parseIso(t.finish),
      days: t.days || 1, after: t.after || [], done: !!t.done
    }));
    const fallbackTbl = el.querySelector("table");
    if (fallbackTbl) fallbackTbl.classList.add("ld-sched-tbl", "hidden");
    let showTable = false, activeDay = null;

    const bar = document.createElement("div"); bar.className = "ladder-bar";
    const lbl = document.createElement("strong"); lbl.textContent = "Schedule"; lbl.style.color = "var(--ld-ink)";
    const hint = document.createElement("span"); hint.textContent = "Drag right edge of a bar to resize";
    const toggle = document.createElement("button"); toggle.className = "ladder-btn"; toggle.type = "button"; toggle.textContent = "Table"; toggle.style.marginLeft = "auto";
    bar.append(lbl, hint, toggle);
    const wrap = document.createElement("div"); wrap.className = "ld-gantt-wrap";
    el.insertBefore(bar, fallbackTbl);
    el.insertBefore(wrap, fallbackTbl);
    toggle.addEventListener("click", () => {
      showTable = !showTable;
      toggle.classList.toggle("on", showTable);
      wrap.style.display = showTable ? "none" : "";
      if (fallbackTbl) fallbackTbl.classList.toggle("hidden", !showTable);
    });

    const reflow = () => {
      tasks.forEach(t => {
        if (t.after.length) {
          let latest = null;
          t.after.forEach(j => { const p = tasks[j]; if (p && (!latest || p.finish > latest)) latest = p.finish; });
          if (latest) t.start = nextWorkDay(latest);
        }
        t.finish = addWorkDays(t.start, t.days);
      });
    };

    const render = () => {
      const minD = new Date(Math.min(...tasks.map(t => t.start.getTime())));
      const maxD = new Date(Math.max(...tasks.map(t => t.finish.getTime())));
      const span = Math.max(7, dayDiff(minD, maxD) + 3);
      const nameW = 185, dayW = 28, rowH = 30, topH = 26;
      const W = nameW + span * dayW + 16, H = topH + tasks.length * rowH + 10;
      const xOf = d => nameW + dayDiff(minD, d) * dayW;
      let parts = [];
      for (let i = 0; i <= span; i++) {
        const d = new Date(minD); d.setDate(d.getDate() + i);
        const x = nameW + i * dayW;
        if (d.getDay() === 0 || d.getDay() === 6) parts.push('<rect x="' + x + '" y="' + topH + '" width="' + dayW + '" height="' + (H - topH) + '" fill="var(--ld-block)" fill-opacity="0.65"/>');
        parts.push('<line x1="' + x + '" y1="' + topH + '" x2="' + x + '" y2="' + H + '" stroke="var(--ld-line)" stroke-opacity="0.5"/>');
        if (i % 2 === 0) parts.push('<text x="' + (x + 4) + '" y="17" font-size="10.5" fill="var(--ld-dim)">' + d.getDate() + " " + d.toLocaleDateString(undefined, { month: "short" }) + "</text>");
      }
      if (activeDay) {
        const ax = xOf(parseIso(activeDay));
        if (ax >= nameW && ax <= W) parts.push('<line x1="' + ax + '" y1="' + topH + '" x2="' + ax + '" y2="' + H + '" stroke="var(--ld-bad)" stroke-width="1.8" stroke-dasharray="3 3"/>');
      }
      // Dependency arrows
      tasks.forEach((t, i) => {
        t.after.forEach(j => {
          const p = tasks[j]; if (!p) return;
          const x1 = xOf(p.finish) + dayW, y1 = topH + j * rowH + rowH / 2;
          const x2 = xOf(t.start), y2 = topH + i * rowH + rowH / 2;
          const mx = x1 + 8;
          parts.push('<path d="M' + x1 + "," + y1 + " L" + mx + "," + y1 + " L" + mx + "," + y2 + " L" + x2 + "," + y2 + '" fill="none" stroke="var(--ld-faint)" stroke-width="1.3"/>');
        });
      });
      tasks.forEach((t, i) => {
        const y = topH + i * rowH;
        const bx = xOf(t.start), bw = Math.max(dayW, (dayDiff(t.start, t.finish) + 1) * dayW);
        const fill = t.done ? "#8a9a86" : "#9c5626";
        const tip = "<strong>" + L.esc(t.name) + "</strong><br>" + fmtShort(t.start) + " – " + fmtShort(t.finish) + " (" + t.days + (t.days === 1 ? " day" : " days") + ")";
        parts.push('<text class="ld-task-lbl" data-idx="' + i + '" x="8" y="' + (y + 19) + '" font-size="12" fill="var(--ld-ink)" style="cursor:pointer" data-mark-key="' + L.esc(t.name) + '">' + (t.done ? "✓ " : "○ ") + L.esc(t.name.slice(0, 24)) + "</text>");
        parts.push('<rect class="ld-bar" data-idx="' + i + '" x="' + bx + '" y="' + (y + 5) + '" width="' + bw + '" height="20" rx="5" fill="' + fill + '" fill-opacity="' + (t.done ? 0.6 : 0.88) + '" data-mark-key="' + L.esc(t.name) + '" data-tip="' + L.esc(tip) + '" style="cursor:pointer"/>');
        parts.push('<rect class="ld-bar-edge" data-idx="' + i + '" x="' + (bx + bw - 6) + '" y="' + (y + 5) + '" width="8" height="20" fill="transparent"/>');
      });
      wrap.innerHTML = '<svg width="' + W + '" height="' + H + '" viewBox="0 0 ' + W + " " + H + '">' + parts.join("") + "</svg>";
      wrap.querySelectorAll(".ld-bar").forEach(r => {
        const idx = parseInt(r.dataset.idx, 10);
        r.addEventListener("mousemove", ev => { L.tip(r.dataset.tip, ev.clientX, ev.clientY); L.setHover(tasks[idx].name, el); });
        r.addEventListener("mouseleave", () => { L.hideTip(); L.setHover(null, el); });
        r.addEventListener("click", () => { tasks[idx].done = !tasks[idx].done; L.setTodo(tasks[idx].name, { done: tasks[idx].done }, el); render(); });
      });
      wrap.querySelectorAll(".ld-task-lbl").forEach(lb => {
        const idx = parseInt(lb.dataset.idx, 10);
        lb.addEventListener("click", () => { tasks[idx].done = !tasks[idx].done; L.setTodo(tasks[idx].name, { done: tasks[idx].done }, el); render(); });
      });
      wrap.querySelectorAll(".ld-bar-edge").forEach(edge => {
        const idx = parseInt(edge.dataset.idx, 10);
        edge.addEventListener("pointerdown", ev => {
          ev.preventDefault(); ev.stopPropagation();
          const startX = ev.clientX, startDays = tasks[idx].days;
          const move = e2 => {
            const delta = Math.round((e2.clientX - startX) / dayW);
            const nd = Math.max(1, startDays + delta);
            if (nd !== tasks[idx].days) { tasks[idx].days = nd; reflow(); render(); }
          };
          const up = () => { window.removeEventListener("pointermove", move); window.removeEventListener("pointerup", up); };
          window.addEventListener("pointermove", move); window.addEventListener("pointerup", up);
        });
      });
    };
    L.on("todo", ev => {
      if (ev.source === el) return;
      let ch = false;
      tasks.forEach(t => { if (L.norm(t.name) === ev.key && typeof ev.state.done === "boolean" && t.done !== ev.state.done) { t.done = ev.state.done; ch = true; } });
      if (ch) render();
    });
    L.on("day", ev => { activeDay = ev.day; render(); });
    render();
  });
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
    if (!data) return;
    const stretches = (data.stretches || []).map(s => Object.assign({}, s));
    const rate = Number(data.rate || 0), cur = data.currency || "$";
    const tbl = el.querySelector("table"); if (!tbl) return;
    const bar = document.createElement("div"); bar.className = "ladder-bar";
    const inp = document.createElement("input"); inp.className = "ladder-input"; inp.placeholder = "Task name…"; inp.style.flex = "1";
    const clock = document.createElement("span"); clock.className = "ld-tl-clock"; clock.textContent = "00:00:00";
    const btn = document.createElement("button"); btn.className = "ladder-btn primary"; btn.type = "button"; btn.textContent = "Start";
    bar.append(inp, clock, btn);
    el.insertBefore(bar, tbl);
    let running = null, timer = 0;

    const money = m => rate > 0 ? (cur + (m / 60 * rate).toFixed(2)) : "";
    const render = () => {
      const tbody = tbl.querySelector("tbody"), tfoot = tbl.querySelector("tfoot");
      if (!tbody || !tfoot) return;
      let lastDay = "";
      tbody.innerHTML = stretches.map(s => {
        const d = s.day === lastDay ? "" : s.day; lastDay = s.day;
        return "<tr><td>" + L.esc(d) + "</td><td>" + L.esc(s.from) + "</td><td>" + L.esc(s.to) + "</td><td>" + L.esc(fmtMin(s.minutes)) + "</td><td>" + L.esc(s.task) + "</td></tr>";
      }).join("");
      const byTask = new Map();
      let total = 0;
      stretches.forEach(s => { total += s.minutes; const k = s.task || "No task"; byTask.set(k, (byTask.get(k) || 0) + s.minutes); });
      let fhtml = '<tr><th colspan="3">Total</th><th>' + L.esc(fmtMin(total)) + "</th><th>" + L.esc(money(total)) + "</th></tr>";
      if (byTask.size > 1) {
        byTask.forEach((m, k) => { fhtml += '<tr><td colspan="3">' + L.esc(k) + "</td><td>" + L.esc(fmtMin(m)) + "</td><td>" + L.esc(money(m)) + "</td></tr>"; });
      }
      tfoot.innerHTML = fhtml;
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
        const row = { day: now.toLocaleDateString(undefined, { day: "numeric", month: "short" }), from: hhmm(now), to: "now", minutes: 0, task: inp.value.trim() || "Work" };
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
  :sheet => JS_SHEET,
  :spreadsheet => JS_SPREADSHEET,
  :sum => JS_SUM,
  :table => JS_TABLE,
  :form => JS_FORM,
  :save => JS_SAVE,
  :sparkline => JS_SPARKLINE,
  :chart => JS_CHART,
  :board => JS_BOARD,
  :calendar => JS_CALENDAR,
  :schedule => JS_SCHEDULE,
  :day => JS_DAY,
  :timelog => JS_TIMELOG,
)
