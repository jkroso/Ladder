# Phase 2 direct PDF content editing & true stream-level redaction.
#
# Supports two backends selectable via `use_mutool::Bool=has_mutool()`:
#   1. MuPDF (`mutool run`): surgical PDF content-stream redaction via
#      `PDFAnnotation.applyRedaction` (strips text glyphs, images, and drawing
#      primitives inside redaction rects while preserving the rest of the page
#      as crisp vector + selectable text) and crisp vector replacement text.
#   2. Zero-dependency macOS fallback (`pdf/bridge.swift`): rasterizes ONLY
#      affected pages at 300 DPI with redaction fills / background patches baked
#      into pixels (leaving untouched pages as crisp original vector pages),
#      and draws replacement text via CoreText as crisp selectable PDF text.

@use "./document" => PDFDoc
@use "./bridge" => PDFBridge
@use "github.com/jkroso/JSON.jl" write_json

export mutool_path, has_mutool, extract_text_blocks,
       apply_redactions!, apply_text_edits!

# ---------------------------------------------------------------------------
# Tool Detection
# ---------------------------------------------------------------------------

const _MUTOOL_FALLBACK_PATHS = (
  "/opt/homebrew/bin/mutool",
  "/usr/local/bin/mutool",
)

"Return the path to the `mutool` executable if installed, or `nothing`."
function mutool_path()::Union{Nothing,String}
  found = Sys.which("mutool")
  if found !== nothing && isfile(found)
    return String(found)
  end
  for candidate in _MUTOOL_FALLBACK_PATHS
    if isfile(candidate)
      return candidate
    end
  end
  nothing
end

"True when `mutool` (MuPDF CLI) is available on this machine."
has_mutool()::Bool = mutool_path() !== nothing

# ---------------------------------------------------------------------------
# Text Block Extraction
# ---------------------------------------------------------------------------

"""
Return editable text spans/lines on 1-based `page` of `path` with PDF-point
bounding rects (`PDFDoc.Rect`), `text`, `font_name`, `font_size`, and `color`.
"""
function extract_text_blocks(path::AbstractString, page::Integer;
                             password::AbstractString="")::Vector{PDFDoc.TextSpan}
  _, spans = PDFBridge.page_text(path, page; password=password)
  spans
end

# ---------------------------------------------------------------------------
# Atomic Copy & Temp File Helpers
# ---------------------------------------------------------------------------

function _atomic_tmp_path(out_abs::String)::String
  dir = dirname(out_abs)
  mkpath(dir)
  tag = string(getpid(), "_", string(rand(UInt64), base=16))
  joinpath(dir, ".$(basename(out_abs)).tmp.$(tag)")
end

function _atomic_copy(in_abs::String, out_abs::String)::String
  in_abs == out_abs && return out_abs
  tmp = _atomic_tmp_path(out_abs)
  try
    cp(in_abs, tmp; force=true)
    mv(tmp, out_abs; force=true)
  catch
    isfile(tmp) && rm(tmp; force=true)
    rethrow()
  end
  out_abs
end

function _rect_vec(r::PDFDoc.Rect)::Vector{Float64}
  Float64[r.x, r.y, r.w, r.h]
end

# ---------------------------------------------------------------------------
# Shared MuPDF JS Helpers (ES5 / MuJS compatible)
# ---------------------------------------------------------------------------

const _MUPDF_COMMON_JS = """
function openPDFOrThrow(path, password) {
  var doc = mupdf.Document.openDocument(path);
  if (doc.needsPassword()) {
    if (!password || !doc.authenticatePassword(password)) {
      throw new Error("PDF is password-protected and could not be unlocked: " + path);
    }
  }
  return doc.asPDF();
}

function pdfRectToMuPDF(page, r) {
  var m = page.getTransform();
  var p1 = mupdf.Point.transform([r[0], r[1]], m);
  var p2 = mupdf.Point.transform([r[0] + r[2], r[1] + r[3]], m);
  return [
    Math.min(p1[0], p2[0]),
    Math.min(p1[1], p2[1]),
    Math.max(p1[0], p2[0]),
    Math.max(p1[1], p2[1])
  ];
}

function parseHexRGB(hex, defRGB) {
  var fallback = defRGB || [0, 0, 0];
  if (!hex || typeof hex !== "string") return fallback;
  var s = hex.replace(/^\\s+|\\s+\$/g, "");
  if (s.charAt(0) === "#") s = s.substring(1);
  if (s.length === 3) {
    s = s.charAt(0) + s.charAt(0) + s.charAt(1) + s.charAt(1) + s.charAt(2) + s.charAt(2);
  }
  if (s.length !== 6 && s.length !== 8) return fallback;
  var r = parseInt(s.substring(0, 2), 16);
  var g = parseInt(s.substring(2, 4), 16);
  var b = parseInt(s.substring(4, 6), 16);
  if (isNaN(r) || isNaN(g) || isNaN(b)) return fallback;
  return [r / 255.0, g / 255.0, b / 255.0];
}

function fmtNum(v) {
  var s = Number(v).toFixed(4);
  s = s.replace(/\\.?0+\$/, "");
  return (s === "-0" || s === "") ? "0" : s;
}

function stripSubsetPrefix(name) {
  if (!name || typeof name !== "string") return "";
  var s = name.replace(/^\\s+|\\s+\$/g, "");
  if (s.length > 7 && s.charAt(6) === "+") {
    var ok = true;
    for (var i = 0; i < 6; i++) {
      var c = s.charCodeAt(i);
      if (c < 65 || c > 90) { ok = false; break; }
    }
    if (ok) return s.substring(7);
  }
  return s;
}

function resolveBase14Name(rawName) {
  var clean = stripSubsetPrefix(rawName);
  var builtins = [
    "Helvetica", "Helvetica-Bold", "Helvetica-Oblique", "Helvetica-BoldOblique",
    "Times-Roman", "Times-Bold", "Times-Italic", "Times-BoldItalic",
    "Courier", "Courier-Bold", "Courier-Oblique", "Courier-BoldOblique"
  ];
  for (var i = 0; i < builtins.length; i++) {
    if (clean === builtins[i]) return clean;
  }
  var low = clean.toLowerCase();
  var isBold = low.indexOf("bold") !== -1 || low.indexOf("black") !== -1 ||
               low.indexOf("heavy") !== -1 || low.indexOf("semibold") !== -1;
  var isItalic = low.indexOf("italic") !== -1 || low.indexOf("oblique") !== -1;
  if (low.indexOf("courier") !== -1 || low.indexOf("mono") !== -1 ||
      low.indexOf("menlo") !== -1 || low.indexOf("monaco") !== -1 ||
      low.indexOf("consolas") !== -1) {
    if (isBold && isItalic) return "Courier-BoldOblique";
    if (isBold) return "Courier-Bold";
    if (isItalic) return "Courier-Oblique";
    return "Courier";
  }
  if (low.indexOf("times") !== -1 || low.indexOf("serif") !== -1 ||
      low.indexOf("georgia") !== -1 || low.indexOf("garamond") !== -1 ||
      low.indexOf("palatino") !== -1) {
    if (isBold && isItalic) return "Times-BoldItalic";
    if (isBold) return "Times-Bold";
    if (isItalic) return "Times-Italic";
    return "Times-Roman";
  }
  if (isBold && isItalic) return "Helvetica-BoldOblique";
  if (isBold) return "Helvetica-Bold";
  if (isItalic) return "Helvetica-Oblique";
  return "Helvetica";
}

function isPurePrintableASCII(str) {
  for (var i = 0; i < str.length; i++) {
    var c = str.charCodeAt(i);
    if (c < 0x20 || c > 0x7E) return false;
  }
  return true;
}

function encodeWinAnsiLiteral(str) {
  var out = "(";
  for (var i = 0; i < str.length; i++) {
    var c = str.charAt(i);
    if (c === "\\\\" || c === "(" || c === ")") out += "\\\\" + c;
    else out += c;
  }
  return out + ")";
}

function encodeCIDHex(font, str) {
  var hex = "<";
  for (var i = 0; i < str.length; i++) {
    var cp = str.charCodeAt(i);
    if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < str.length) {
      var lo = str.charCodeAt(i + 1);
      if (lo >= 0xDC00 && lo <= 0xDFFF) {
        cp = ((cp - 0xD800) << 10) + (lo - 0xDC00) + 0x10000;
        i++;
      }
    }
    var gid = font.encodeCharacter(cp);
    var h = gid.toString(16).toUpperCase();
    while (h.length < 4) h = "0" + h;
    hex += h;
  }
  return hex + ">";
}

function measureTextWidth(font, str, fontSize) {
  var adv = 0;
  for (var i = 0; i < str.length; i++) {
    var cp = str.charCodeAt(i);
    if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < str.length) {
      var lo = str.charCodeAt(i + 1);
      if (lo >= 0xDC00 && lo <= 0xDFFF) {
        cp = ((cp - 0xD800) << 10) + (lo - 0xDC00) + 0x10000;
        i++;
      }
    }
    var gid = font.encodeCharacter(cp);
    adv += font.advanceGlyph(gid);
  }
  return adv * fontSize;
}

function cloneDict(pdf, dictObj) {
  var copy = pdf.newDictionary();
  var resolved = (dictObj && dictObj.isIndirect()) ? dictObj.resolve() : dictObj;
  if (resolved && resolved.isDictionary()) {
    resolved.forEach(function(val, key) {
      copy.put(key, val);
    });
  }
  return copy;
}

function ensurePageFontDict(pdf, pageDict) {
  var res = pageDict.get("Resources");
  if (!res || res.isNull()) {
    var inherited = pageDict.getInheritable("Resources");
    res = (inherited && !inherited.isNull()) ? cloneDict(pdf, inherited) : pdf.newDictionary();
    pageDict.put("Resources", res);
  } else if (res.isIndirect()) {
    res = cloneDict(pdf, res);
    pageDict.put("Resources", res);
  }
  var fontDict = res.get("Font");
  if (!fontDict || fontDict.isNull()) {
    fontDict = pdf.newDictionary();
    res.put("Font", fontDict);
  } else if (fontDict.isIndirect()) {
    fontDict = cloneDict(pdf, fontDict);
    res.put("Font", fontDict);
  }
  return fontDict;
}

function makeFontAllocator(pdf, fontDict) {
  var cache = {};
  var counter = 1;
  return function(base14Name, useCID) {
    var cacheKey = base14Name + (useCID ? ":cid" : ":simple");
    if (cache[cacheKey]) return cache[cacheKey];
    var font = new mupdf.Font(base14Name);
    var ref = useCID ? pdf.addFont(font) : pdf.addSimpleFont(font);
    var resKey = "LadderF" + counter;
    while (fontDict.get(resKey) && !fontDict.get(resKey).isNull()) {
      counter++;
      resKey = "LadderF" + counter;
    }
    counter++;
    fontDict.put(resKey, ref);
    var entry = { key: resKey, font: font, cid: useCID };
    cache[cacheKey] = entry;
    return entry;
  };
}

function appendPageStream(pdf, pageDict, opsStr) {
  if (!opsStr || opsStr.length === 0) return;
  var qStart = pdf.addStream("q\\n");
  var qEndAndOps = pdf.addStream("Q\\n" + opsStr);
  var oldContents = pageDict.get("Contents");
  var arr = pdf.newArray();
  arr.push(qStart);
  if (oldContents && !oldContents.isNull()) {
    var resolved = oldContents.isIndirect() ? oldContents.resolve() : oldContents;
    if (resolved && resolved.isArray()) {
      for (var i = 0; i < resolved.length; i++) {
        arr.push(resolved.get(i));
      }
    } else {
      arr.push(oldContents);
    }
  }
  arr.push(qEndAndOps);
  pageDict.put("Contents", arr);
}
"""

const _MUPDF_REDACT_JS = _MUPDF_COMMON_JS * """
var spec = JSON.parse(read(scriptArgs[0]));
var pdf = openPDFOrThrow(spec.in_path, spec.password || "");
var pageCount = pdf.countPages();

var byPage = {};
var pageOrder = [];
for (var i = 0; i < spec.redactions.length; i++) {
  var item = spec.redactions[i];
  var pg = item.page;
  if (pg < 1 || pg > pageCount) {
    throw new Error("Redaction page index " + pg + " out of range (1.." + pageCount + ")");
  }
  if (!byPage[pg]) {
    byPage[pg] = [];
    pageOrder.push(pg);
  }
  byPage[pg].push(item);
}

for (var pi = 0; pi < pageOrder.length; pi++) {
  var pageNum = pageOrder[pi];
  var reds = byPage[pageNum];
  var page = pdf.loadPage(pageNum - 1);

  // 1. Surgically remove underlying glyphs, images, and covered vector art inside each rect
  for (var ri = 0; ri < reds.length; ri++) {
    var muRect = pdfRectToMuPDF(page, reds[ri].rect);
    var annot = page.createAnnotation("Redact");
    annot.setRect(muRect);
    annot.update();
    annot.applyRedaction(
      false,
      mupdf.PDFPage.REDACT_IMAGE_PIXELS,
      mupdf.PDFPage.REDACT_LINE_ART_REMOVE_IF_COVERED,
      mupdf.PDFPage.REDACT_TEXT_REMOVE
    );
  }

  // 2. Paint solid fill color + optional centered overlay label in PDF user space
  var pageDict = page.getObject();
  var needsFont = false;
  for (var ri = 0; ri < reds.length; ri++) {
    if (reds[ri].label && reds[ri].label.replace(/^\\s+|\\s+\$/g, "").length > 0) {
      needsFont = true;
      break;
    }
  }
  var allocFont = needsFont ? makeFontAllocator(pdf, ensurePageFontDict(pdf, pageDict)) : null;

  var ops = "";
  for (var ri = 0; ri < reds.length; ri++) {
    var r = reds[ri].rect;
    var rgb = parseHexRGB(reds[ri].color, [0, 0, 0]);
    ops += "q " + fmtNum(rgb[0]) + " " + fmtNum(rgb[1]) + " " + fmtNum(rgb[2]) + " rg " +
           fmtNum(r[0]) + " " + fmtNum(r[1]) + " " + fmtNum(r[2]) + " " + fmtNum(r[3]) + " re f Q\\n";

    var label = (reds[ri].label || "").replace(/\\t/g, "    ").replace(/^\\s+|\\s+\$/g, "");
    if (label.length > 0 && r[2] > 4 && r[3] > 4) {
      var useCID = !isPurePrintableASCII(label);
      var fEntry = allocFont("Helvetica-Bold", useCID);
      var fSize = Math.max(4.0, Math.min(r[3] * 0.72, 18.0));
      var lw = measureTextWidth(fEntry.font, label, fSize);
      var maxW = r[2] * 0.90;
      if (lw > maxW && lw > 0.1) {
        fSize = Math.max(4.0, fSize * (maxW / lw));
        lw = measureTextWidth(fEntry.font, label, fSize);
      }
      var lum = 0.299 * rgb[0] + 0.587 * rgb[1] + 0.114 * rgb[2];
      var fg = lum < 0.5 ? [1, 1, 1] : [0, 0, 0];
      var tx = r[0] + (r[2] - lw) / 2.0;
      var ty = r[1] + (r[3] - fSize * 0.72) / 2.0;
      var encoded = useCID ? encodeCIDHex(fEntry.font, label) : encodeWinAnsiLiteral(label);
      ops += "q " + fmtNum(r[0]) + " " + fmtNum(r[1]) + " " + fmtNum(r[2]) + " " + fmtNum(r[3]) + " re W n " +
             "BT /" + fEntry.key + " " + fmtNum(fSize) + " Tf " +
             fmtNum(fg[0]) + " " + fmtNum(fg[1]) + " " + fmtNum(fg[2]) + " rg " +
             fmtNum(tx) + " " + fmtNum(ty) + " Td " + encoded + " Tj ET Q\\n";
    }
  }
  appendPageStream(pdf, pageDict, ops);
}

pdf.save(spec.out_path, "garbage=4,compress");
"""

const _MUPDF_EDIT_TEXT_JS = _MUPDF_COMMON_JS * """
var spec = JSON.parse(read(scriptArgs[0]));
var pdf = openPDFOrThrow(spec.in_path, spec.password || "");
var pageCount = pdf.countPages();

var byPage = {};
var pageOrder = [];
for (var i = 0; i < spec.edits.length; i++) {
  var item = spec.edits[i];
  var pg = item.page;
  if (pg < 1 || pg > pageCount) {
    throw new Error("Text edit page index " + pg + " out of range (1.." + pageCount + ")");
  }
  if (!byPage[pg]) {
    byPage[pg] = [];
    pageOrder.push(pg);
  }
  byPage[pg].push(item);
}

for (var pi = 0; pi < pageOrder.length; pi++) {
  var pageNum = pageOrder[pi];
  var edits = byPage[pageNum];
  var page = pdf.loadPage(pageNum - 1);

  // 1. Surgically strip original text glyphs inside each edit rect without painting any box
  for (var ei = 0; ei < edits.length; ei++) {
    var muRect = pdfRectToMuPDF(page, edits[ei].rect);
    var annot = page.createAnnotation("Redact");
    annot.setRect(muRect);
    annot.update();
    annot.applyRedaction(
      false,
      mupdf.PDFPage.REDACT_IMAGE_NONE,
      mupdf.PDFPage.REDACT_LINE_ART_NONE,
      mupdf.PDFPage.REDACT_TEXT_REMOVE
    );
  }

  // 2. Draw crisp vector replacement text directly onto the page content stream
  var pageDict = page.getObject();
  var needsFont = false;
  for (var ei = 0; ei < edits.length; ei++) {
    if (edits[ei].replacement && edits[ei].replacement.length > 0) {
      needsFont = true;
      break;
    }
  }
  if (!needsFont) continue;

  var allocFont = makeFontAllocator(pdf, ensurePageFontDict(pdf, pageDict));
  var ops = "";

  for (var ei = 0; ei < edits.length; ei++) {
    var ed = edits[ei];
    var rep = ed.replacement || "";
    if (rep.length === 0) continue;

    var r = ed.rect;
    var fSize = Math.max(4.0, Number(ed.font_size) || 12.0);
    var rgb = parseHexRGB(ed.color, [0, 0, 0]);
    var base14 = resolveBase14Name(ed.font_name || "Helvetica");
    var normText = rep.replace(/\\r\\n/g, "\\n").replace(/\\r/g, "\\n").replace(/\\t/g, "    ");
    var lines = normText.split("\\n");
    var lineStep = fSize * 1.2;
    var firstY = (lines.length <= 1) ? (r[1] + 0.22 * fSize) : (r[1] + r[3] - 0.85 * fSize);

    for (var li = 0; li < lines.length; li++) {
      var lineStr = lines[li];
      if (lineStr.length === 0) continue;
      var useCID = !isPurePrintableASCII(lineStr);
      var fEntry = allocFont(base14, useCID);
      var encoded = useCID ? encodeCIDHex(fEntry.font, lineStr) : encodeWinAnsiLiteral(lineStr);
      var ty = firstY - li * lineStep;
      ops += "q BT /" + fEntry.key + " " + fmtNum(fSize) + " Tf " +
             fmtNum(rgb[0]) + " " + fmtNum(rgb[1]) + " " + fmtNum(rgb[2]) + " rg " +
             fmtNum(r[0]) + " " + fmtNum(ty) + " Td " + encoded + " Tj ET Q\\n";
    }
  }

  appendPageStream(pdf, pageDict, ops);
}

pdf.save(spec.out_path, "garbage=4,compress");
"""

# ---------------------------------------------------------------------------
# MuPDF Subprocess Runner
# ---------------------------------------------------------------------------

function _run_mutool_script(script_src::String, spec::Dict{String,Any}, out_abs::String)::String
  mt = mutool_path()
  mt === nothing && error("mutool executable not found; install mupdf-tools or pass use_mutool=false")
  tmp_out = _atomic_tmp_path(out_abs)
  spec["out_path"] = tmp_out
  try
    mktempdir() do tmpdir
      script_path = joinpath(tmpdir, "op.js")
      spec_path = joinpath(tmpdir, "spec.json")
      write(script_path, script_src)
      write(spec_path, write_json(spec))

      cmd = Cmd(String[mt, "run", script_path, spec_path])
      out_io = IOBuffer()
      err_io = IOBuffer()
      proc = run(pipeline(ignorestatus(cmd); stdout=out_io, stderr=err_io))
      if proc.exitcode != 0
        err_str = strip(String(take!(err_io)))
        out_str = strip(String(take!(out_io)))
        msg = !isempty(err_str) ? err_str : (!isempty(out_str) ? out_str : "mutool exited with code $(proc.exitcode)")
        error("mutool failed: $(msg)")
      end
    end
    isfile(tmp_out) || error("mutool did not produce output file at $(tmp_out)")
    mv(tmp_out, out_abs; force=true)
  catch
    isfile(tmp_out) && rm(tmp_out; force=true)
    rethrow()
  end
  out_abs
end

# ---------------------------------------------------------------------------
# Public API: True Content-Removing Redaction & In-Place Text Editing
# ---------------------------------------------------------------------------

"""
Apply true content-removing redactions in `redactions` to `in_path`, writing
atomically to `out_path` (safe when `in_path == out_path`).

- When `use_mutool=true`, uses MuPDF's stream-level `applyRedaction` to strip
  underlying glyphs, images, and covered vector art while keeping the rest of
  the page crisp vector text, then paints `r.color` and optional `r.label`.
- When `use_mutool=false`, uses the zero-dependency macOS fallback which
  rasterizes only redacted pages at 300 DPI with redactions baked into pixels
  while leaving untouched pages as crisp original vectors.
"""
function apply_redactions!(in_path::AbstractString,
                           out_path::AbstractString,
                           redactions::AbstractVector{PDFDoc.Redaction};
                           password::AbstractString="",
                           use_mutool::Bool=has_mutool())::String
  in_abs = abspath(String(in_path))
  out_abs = abspath(String(out_path))
  isfile(in_abs) || error("Input PDF not found: $(in_path)")

  active = PDFDoc.Redaction[]
  for r in redactions
    nr = PDFDoc.normalize_rect(r.rect)
    isempty(nr) && continue
    push!(active, PDFDoc.Redaction(
      id=r.id,
      page=r.page,
      rect=nr,
      color=isempty(r.color) ? "#000000" : r.color,
      label=r.label
    ))
  end

  isempty(active) && return _atomic_copy(in_abs, out_abs)

  if use_mutool
    reds_json = [
      Dict{String,Any}(
        "page" => r.page,
        "rect" => _rect_vec(r.rect),
        "color" => r.color,
        "label" => r.label
      )
      for r in active
    ]
    spec = Dict{String,Any}(
      "in_path" => in_abs,
      "password" => String(password),
      "redactions" => reds_json
    )
    return _run_mutool_script(_MUPDF_REDACT_JS, spec, out_abs)
  else
    return PDFBridge.redact_fallback(in_abs, out_abs, active; password=password)
  end
end

"""
Replace baked text inside each `edit.rect` on `edit.page` with `edit.replacement`
using matching `font_name`, `font_size`, and `color`, writing atomically to
`out_path` (safe when `in_path == out_path`).

- When `use_mutool=true`, uses MuPDF's transparent stream redaction to remove
  original glyphs inside `edit.rect` and writes `edit.replacement` directly into
  the page content stream as crisp vector PDF text.
- When `use_mutool=false`, uses the zero-dependency macOS fallback to erase
  original glyphs inside `edit.rect` (preserving untouched lines as searchable
  and untouched pages as original vectors) and draws `edit.replacement` as crisp
  CoreText PDF text.
"""
function apply_text_edits!(in_path::AbstractString,
                           out_path::AbstractString,
                           edits::AbstractVector{PDFDoc.TextEdit};
                           password::AbstractString="",
                           use_mutool::Bool=has_mutool())::String
  in_abs = abspath(String(in_path))
  out_abs = abspath(String(out_path))
  isfile(in_abs) || error("Input PDF not found: $(in_path)")

  active = PDFDoc.TextEdit[]
  for e in edits
    nr = PDFDoc.normalize_rect(e.rect)
    isempty(nr) && continue
    push!(active, PDFDoc.TextEdit(
      id=e.id,
      page=e.page,
      rect=nr,
      original=e.original,
      replacement=e.replacement,
      font_name=isempty(e.font_name) ? "Helvetica" : e.font_name,
      font_size=e.font_size > 0 ? e.font_size : 12.0,
      color=isempty(e.color) ? "#000000" : e.color
    ))
  end

  isempty(active) && return _atomic_copy(in_abs, out_abs)

  if use_mutool
    edits_json = [
      Dict{String,Any}(
        "page" => e.page,
        "rect" => _rect_vec(e.rect),
        "original" => e.original,
        "replacement" => e.replacement,
        "font_name" => e.font_name,
        "font_size" => e.font_size,
        "color" => e.color
      )
      for e in active
    ]
    spec = Dict{String,Any}(
      "in_path" => in_abs,
      "password" => String(password),
      "edits" => edits_json
    )
    return _run_mutool_script(_MUPDF_EDIT_TEXT_JS, spec, out_abs)
  else
    return PDFBridge.edit_text_fallback(in_abs, out_abs, active; password=password)
  end
end
