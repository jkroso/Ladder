// Native macOS PDFKit + CoreGraphics + Vision CLI helper for Ladder's PDF editor.
//
// Subcommands:
//   inspect <pdf> [--password <pw>]
//   text <pdf> <page> [--password <pw>]
//   search <pdf> <query> [--password <pw>]
//   select <pdf> <page> <x1> <y1> <x2> <y2> [--password <pw>]
//   save <in.pdf> <out.pdf> <ops.json> [--password <pw>]
//   flatten <in.pdf> <out.pdf> [--password <pw>]
//   extract <in.pdf> <out.pdf> <pages_csv> [--password <pw>]
//   ocr <in.pdf> <out.pdf> [--pages 1,2] [--password <pw>]
//   compress <in.pdf> <out.pdf> [--dpi 150] [--quality 0.72] [--password <pw>]
//   make-fixture <out.pdf>
//   make-scanned-fixture <out.pdf>

import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

// ---------------------------------------------------------------------------
// Custom Annotation Subclasses for Crisp Appearance
// ---------------------------------------------------------------------------

/// Stamp annotation that draws a crisp bordered badge with label text.
final class LadderStampAnnotation: PDFAnnotation {
  var stampText: String = "APPROVED"
  var badgeColor: NSColor = NSColor(srgbRed: 0.85, green: 0.15, blue: 0.15, alpha: 1.0)

  override func draw(with box: PDFDisplayBox, in context: CGContext) {
    context.saveGState()
    let rect = self.bounds
    let strokeW = max(2.0, min(rect.width, rect.height) * 0.06)
    let inset = rect.insetBy(dx: strokeW, dy: strokeW)
    let path = CGPath(roundedRect: inset, cornerWidth: 6, cornerHeight: 6, transform: nil)
    context.setStrokeColor(badgeColor.cgColor)
    context.setLineWidth(strokeW)
    context.addPath(path)
    context.strokePath()

    let label = stampText.isEmpty ? "STAMP" : stampText
    let fontSize = max(10.0, min(inset.height * 0.55, (inset.width * 0.85) / max(1.0, CGFloat(label.count) * 0.62)))
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
    let attrs: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: badgeColor
    ]
    let attrStr = NSAttributedString(string: label, attributes: attrs)
    let line = CTLineCreateWithAttributedString(attrStr)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
    let tx = inset.midX - width / 2.0
    let ty = inset.midY - (ascent - descent) / 2.0
    context.textMatrix = .identity
    context.textPosition = CGPoint(x: tx, y: ty)
    CTLineDraw(line, context)
    context.restoreGState()
  }
}

/// Image annotation that draws a CGImage directly into its annotation bounds.
final class LadderImageAnnotation: PDFAnnotation {
  var cgImage: CGImage?

  override func draw(with box: PDFDisplayBox, in context: CGContext) {
    guard let img = cgImage else {
      super.draw(with: box, in: context)
      return
    }
    context.saveGState()
    context.draw(img, in: self.bounds)
    context.restoreGState()
  }
}

// ---------------------------------------------------------------------------
// Main CLI Entrypoint
// ---------------------------------------------------------------------------

@main
struct PDFBridge {
  static let ladderSubjPrefix = "ladder:"
  static let subjKey = PDFAnnotationKey(rawValue: "/Subj")
  static let ladderMetaKey = PDFAnnotationKey(rawValue: "/LadderMeta")
  static let creationDateKey = PDFAnnotationKey(rawValue: "/CreationDate")
  static let caOpacityKey = PDFAnnotationKey(rawValue: "/CA")

  static func main() {
    let rawArgs = Array(CommandLine.arguments.dropFirst())
    guard let subcmd = rawArgs.first else {
      fail("Missing subcommand")
    }
    let rest = Array(rawArgs.dropFirst())

    switch subcmd {
    case "inspect":
      cmdInspect(rest)
    case "text":
      cmdText(rest)
    case "search":
      cmdSearch(rest)
    case "select":
      cmdSelect(rest)
    case "save":
      cmdSave(rest)
    case "flatten":
      cmdFlatten(rest)
    case "extract":
      cmdExtract(rest)
    case "ocr":
      cmdOCR(rest)
    case "compress":
      cmdCompress(rest)
    case "make-fixture":
      cmdMakeFixture(rest)
    case "make-scanned-fixture":
      cmdMakeScannedFixture(rest)
    default:
      fail("Unknown subcommand: \(subcmd)")
    }
  }

  // -------------------------------------------------------------------------
  // Error & IO Utilities
  // -------------------------------------------------------------------------

  static func fail(_ message: String, code: Int32 = 1) -> Never {
    let line = "error: \(message)\n"
    if let data = line.data(using: .utf8) {
      FileHandle.standardError.write(data)
    }
    exit(code)
  }

  static func exitNotFound(_ path: String) -> Never {
    fail("File not found: \(path)", code: 2)
  }

  static func emitJSON(_ object: Any) {
    do {
      let data = try JSONSerialization.data(withJSONObject: object, options: [])
      FileHandle.standardOutput.write(data)
      FileHandle.standardOutput.write(Data([0x0A]))
    } catch {
      fail("Failed to serialize JSON: \(error.localizedDescription)")
    }
  }

  struct ParsedArgs {
    var positionals: [String] = []
    var options: [String: String] = [:]
  }

  static func parseArgs(_ args: [String], valuedFlags: Set<String>) -> ParsedArgs {
    var out = ParsedArgs()
    var i = 0
    while i < args.count {
      let arg = args[i]
      if valuedFlags.contains(arg) {
        guard i + 1 < args.count else {
          fail("Missing value for flag \(arg)")
        }
        out.options[arg] = args[i + 1]
        i += 2
      } else {
        out.positionals.append(arg)
        i += 1
      }
    }
    return out
  }

  static func atomicWrite(to outPath: String, _ writer: (URL) throws -> Void) {
    let outURL = URL(fileURLWithPath: outPath).standardizedFileURL
    let dirURL = outURL.deletingLastPathComponent()
    do {
      try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
    } catch {
      fail("Could not create output directory \(dirURL.path): \(error.localizedDescription)")
    }
    let tmpName = ".\(outURL.lastPathComponent).tmp.\(ProcessInfo.processInfo.processIdentifier).\(UUID().uuidString)"
    let tmpURL = dirURL.appendingPathComponent(tmpName)
    defer {
      if FileManager.default.fileExists(atPath: tmpURL.path) {
        try? FileManager.default.removeItem(at: tmpURL)
      }
    }
    do {
      try writer(tmpURL)
    } catch {
      fail("Failed writing \(outPath): \(error.localizedDescription)")
    }
    guard FileManager.default.fileExists(atPath: tmpURL.path) else {
      fail("Output was not created at \(tmpURL.path)")
    }
    if rename(tmpURL.path, outURL.path) != 0 {
      let errStr = String(cString: strerror(errno))
      fail("Failed moving temp file to \(outURL.path): \(errStr)")
    }
  }

  static func loadPDF(_ path: String, password: String?, allowLocked: Bool = false) -> PDFDocument {
    guard FileManager.default.fileExists(atPath: path) else {
      exitNotFound(path)
    }
    let url = URL(fileURLWithPath: path)
    guard let doc = PDFDocument(url: url) else {
      fail("Could not load PDF: \(path)")
    }
    if doc.isLocked {
      if let pw = password {
        _ = doc.unlock(withPassword: pw)
      }
      if doc.isLocked && !allowLocked {
        fail("PDF is password-protected and could not be unlocked: \(path)")
      }
    }
    return doc
  }

  static func getPage(_ doc: PDFDocument, oneBased: Int) -> PDFPage {
    guard oneBased >= 1 && oneBased <= doc.pageCount, let page = doc.page(at: oneBased - 1) else {
      fail("Page index \(oneBased) out of range (1..\(doc.pageCount))")
    }
    return page
  }

  // -------------------------------------------------------------------------
  // Conversion Helpers
  // -------------------------------------------------------------------------

  static func normalizeRotation(_ deg: Int) -> Int {
    let r = ((deg % 360) + 360) % 360
    switch r {
    case 45..<135: return 90
    case 135..<225: return 180
    case 225..<315: return 270
    default: return 0
    }
  }

  static func rectToArray(_ r: CGRect) -> [Double] {
    [Double(r.origin.x), Double(r.origin.y), Double(r.size.width), Double(r.size.height)]
  }

  static func arrayToRect(_ arr: Any?) -> CGRect? {
    guard let list = arr as? [Any], list.count == 4 else { return nil }
    let vals = list.compactMap { ($0 as? NSNumber)?.doubleValue }
    guard vals.count == 4 else { return nil }
    return CGRect(x: vals[0], y: vals[1], width: vals[2], height: vals[3])
  }

  static func displayedSize(of page: PDFPage) -> CGSize {
    let crop = page.bounds(for: .cropBox)
    let rot = normalizeRotation(page.rotation)
    if rot == 90 || rot == 270 {
      return CGSize(width: crop.height, height: crop.width)
    }
    return CGSize(width: crop.width, height: crop.height)
  }

  static func cleanSubtype(_ raw: String?) -> String {
    guard let s = raw else { return "" }
    return s.hasPrefix("/") ? String(s.dropFirst()) : s
  }

  static func colorToHex(_ color: NSColor?) -> String {
    guard let c = color?.usingColorSpace(.sRGB) else { return "" }
    if c.alphaComponent <= 0.001 { return "" }
    let r = max(0, min(255, Int(round(c.redComponent * 255.0))))
    let g = max(0, min(255, Int(round(c.greenComponent * 255.0))))
    let b = max(0, min(255, Int(round(c.blueComponent * 255.0))))
    return String(format: "#%02x%02x%02x", r, g, b)
  }

  static func hexToColor(_ hex: String, alpha: CGFloat = 1.0) -> NSColor? {
    let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return nil }
    var s = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
    if s.count == 3 {
      s = s.map { "\($0)\($0)" }.joined()
    }
    guard s.count == 6 || s.count == 8, let value = UInt64(s, radix: 16) else {
      return nil
    }
    if s.count == 6 {
      let r = CGFloat((value >> 16) & 0xFF) / 255.0
      let g = CGFloat((value >> 8) & 0xFF) / 255.0
      let b = CGFloat(value & 0xFF) / 255.0
      return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    } else {
      let r = CGFloat((value >> 24) & 0xFF) / 255.0
      let g = CGFloat((value >> 16) & 0xFF) / 255.0
      let b = CGFloat((value >> 8) & 0xFF) / 255.0
      let a = (CGFloat(value & 0xFF) / 255.0) * alpha
      return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
  }

  static func alignToString(_ align: NSTextAlignment) -> String {
    switch align {
    case .center: return "center"
    case .right: return "right"
    default: return "left"
    }
  }

  static func stringToAlign(_ s: String) -> NSTextAlignment {
    switch s.lowercased() {
    case "center": return .center
    case "right": return .right
    default: return .left
    }
  }

  static func isoDate(_ date: Date?) -> String {
    guard let d = date else { return "" }
    let fmt = ISO8601DateFormatter()
    return fmt.string(from: d)
  }

  static func parseISODate(_ str: String) -> Date? {
    guard !str.isEmpty else { return nil }
    let fmt = ISO8601DateFormatter()
    return fmt.date(from: str)
  }

  static func extractLadderMeta(from annot: PDFAnnotation) -> [String: Any]? {
    if let raw = annot.value(forAnnotationKey: ladderMetaKey) as? String,
       let data = raw.data(using: .utf8),
       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
      return obj
    }
    if let subj = annot.value(forAnnotationKey: subjKey) as? String,
       subj.hasPrefix(ladderSubjPrefix) {
      let jsonPart = String(subj.dropFirst(ladderSubjPrefix.count))
      if let data = jsonPart.data(using: .utf8),
         let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
        return obj
      }
    }
    return nil
  }

  static func attachLadderMeta(_ meta: [String: Any], to annot: PDFAnnotation) {
    guard let data = try? JSONSerialization.data(withJSONObject: meta, options: []),
          let str = String(data: data, encoding: .utf8) else { return }
    annot.setValue(ladderSubjPrefix + str, forAnnotationKey: subjKey)
    annot.setValue(str, forAnnotationKey: ladderMetaKey)
  }

  static func makeBlankPage(width: CGFloat, height: CGFloat) -> PDFPage {
    let w = max(1.0, width)
    let h = max(1.0, height)
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: w, height: h)
    guard let consumer = CGDataConsumer(data: data as CFMutableData),
          let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
      fail("Could not create blank PDF page context")
    }
    ctx.beginPage(mediaBox: &box)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(box)
    ctx.endPage()
    ctx.closePDF()
    guard let tmpDoc = PDFDocument(data: data as Data), let page = tmpDoc.page(at: 0) else {
      fail("Could not materialize blank PDFPage")
    }
    return page
  }

  // -------------------------------------------------------------------------
  // Widget Inspection Helper
  // -------------------------------------------------------------------------

  static func widgetOnState(_ annot: PDFAnnotation) -> String {
    // 1. Standard PDF /Opt array on button widgets holds explicit export value(s)
    if let opts = annot.value(forAnnotationKey: .widgetOptions) as? [Any],
       let first = opts.first as? String {
      let clean = first.hasPrefix("/") ? String(first.dropFirst()) : first
      if !clean.isEmpty && clean != "Off" {
        return clean
      }
    }
    // 2. Check /AP -> /N dictionary keys for explicit non-"Off" state name
    if let ap = annot.value(forAnnotationKey: .appearanceDictionary) as? [AnyHashable: Any],
       let normal = ap["/N"] as? [AnyHashable: Any] ?? ap["N"] as? [AnyHashable: Any] {
      for k in normal.keys {
        let ks = "\(k)"
        let clean = ks.hasPrefix("/") ? String(ks.dropFirst()) : ks
        if !clean.isEmpty && clean != "Off" {
          return clean
        }
      }
    }
    // 3. Fallback to PDFKit's buttonWidgetStateString
    let s = annot.buttonWidgetStateString
    if !s.isEmpty && s != "Off" {
      return s.hasPrefix("/") ? String(s.dropFirst()) : s
    }
    return "Yes"
  }

  static func widgetKind(_ annot: PDFAnnotation) -> String {
    let ft = annot.widgetFieldType
    if ft == .text {
      return "text"
    } else if ft == .choice {
      return "choice"
    } else if ft == .signature {
      return "signature"
    } else if ft == .button {
      switch annot.widgetControlType {
      case .checkBoxControl: return "checkbox"
      case .radioButtonControl: return "radio"
      case .pushButtonControl: return "button"
      case .unknownControl:
        let ff = (annot.value(forAnnotationKey: .widgetFieldFlags) as? NSNumber)?.intValue ?? 0
        if (ff & (1 << 16)) != 0 { return "button" }
        if (ff & (1 << 15)) != 0 { return "radio" }
        return "checkbox"
      @unknown default:
        let ff = (annot.value(forAnnotationKey: .widgetFieldFlags) as? NSNumber)?.intValue ?? 0
        if (ff & (1 << 16)) != 0 { return "button" }
        if (ff & (1 << 15)) != 0 { return "radio" }
        return "checkbox"
      }
    }
    // Fallback via raw /FT key
    let rawFT = cleanSubtype(annot.value(forAnnotationKey: .widgetFieldType) as? String)
    switch rawFT {
    case "Tx": return "text"
    case "Ch": return "choice"
    case "Sig": return "signature"
    case "Btn":
      let ff = (annot.value(forAnnotationKey: .widgetFieldFlags) as? NSNumber)?.intValue ?? 0
      if (ff & (1 << 16)) != 0 { return "button" }
      if (ff & (1 << 15)) != 0 { return "radio" }
      return "checkbox"
    default:
      return "text"
    }
  }

  static func inspectWidget(_ annot: PDFAnnotation, pageIndex: Int, ordinal: Int) -> [String: Any] {
    let kind = widgetKind(annot)
    let nm = (annot.value(forAnnotationKey: .name) as? String) ?? ""
    let id = nm.isEmpty ? "f_\(pageIndex)_\(ordinal)" : nm
    let name = annot.fieldName ?? ""
    let tu = (annot.value(forAnnotationKey: .widgetTextLabelUI) as? String) ?? ""
    let cap = annot.caption ?? ""
    let contents = annot.contents ?? ""
    let label = !tu.isEmpty ? tu : (!cap.isEmpty ? cap : (!contents.isEmpty ? contents : name))

    let onState = (kind == "checkbox" || kind == "radio") ? widgetOnState(annot) : "Yes"
    let isChecked = (kind == "checkbox" || kind == "radio") ? (annot.buttonWidgetState == .onState) : false

    var value = annot.widgetStringValue ?? ""
    if kind == "radio" && isChecked && value.isEmpty {
      value = onState
    } else if kind == "signature" && value.isEmpty && !contents.isEmpty {
      value = contents
    }

    let options = annot.choices ?? []
    let fontSize = Double(annot.font?.pointSize ?? 0.0)

    return [
      "id": id,
      "name": name,
      "label": label,
      "kind": kind,
      "page": pageIndex,
      "rect": rectToArray(annot.bounds),
      "value": value,
      "checked": isChecked,
      "on_state": onState,
      "options": options,
      "multiline": annot.isMultiline,
      "comb": annot.hasComb,
      "max_len": annot.maximumLength,
      "font_size": fontSize,
      "align": alignToString(annot.alignment),
      "read_only": annot.isReadOnly
    ]
  }

  // -------------------------------------------------------------------------
  // Non-Widget Annotation Inspection Helper
  // -------------------------------------------------------------------------

  static func extractQuads(from annot: PDFAnnotation) -> [[Double]] {
    guard let pts = annot.quadrilateralPoints, pts.count >= 4 else { return [] }
    var quads: [[Double]] = []
    let ox = annot.bounds.origin.x
    let oy = annot.bounds.origin.y
    var i = 0
    while i + 3 < pts.count {
      let p0 = pts[i].pointValue
      let p1 = pts[i + 1].pointValue
      let p2 = pts[i + 2].pointValue
      let p3 = pts[i + 3].pointValue
      let xs = [p0.x, p1.x, p2.x, p3.x].map { Double($0 + ox) }
      let ys = [p0.y, p1.y, p2.y, p3.y].map { Double($0 + oy) }
      if let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() {
        quads.append([minX, minY, maxX - minX, maxY - minY])
      }
      i += 4
    }
    return quads
  }

  static func extractStrokes(from annot: PDFAnnotation) -> [[[Double]]] {
    guard let paths = annot.paths, !paths.isEmpty else { return [] }
    var strokes: [[[Double]]] = []
    let ox = Double(annot.bounds.origin.x)
    let oy = Double(annot.bounds.origin.y)
    var pts = [NSPoint](repeating: .zero, count: 3)
    for bp in paths {
      var current: [[Double]] = []
      for idx in 0..<bp.elementCount {
        let elem = bp.element(at: idx, associatedPoints: &pts)
        switch elem {
        case .moveTo:
          if !current.isEmpty {
            strokes.append(current)
            current = []
          }
          current.append([Double(pts[0].x) + ox, Double(pts[0].y) + oy])
        case .lineTo:
          current.append([Double(pts[0].x) + ox, Double(pts[0].y) + oy])
        case .curveTo, .cubicCurveTo:
          current.append([Double(pts[2].x) + ox, Double(pts[2].y) + oy])
        case .quadraticCurveTo:
          current.append([Double(pts[1].x) + ox, Double(pts[1].y) + oy])
        case .closePath:
          if let first = current.first {
            current.append(first)
          }
        @unknown default:
          break
        }
      }
      if !current.isEmpty {
        strokes.append(current)
      }
    }
    return strokes
  }

  static func inspectAnnotation(_ annot: PDFAnnotation, pageIndex: Int, ordinal: Int) -> [String: Any]? {
    let subtype = cleanSubtype(annot.type)
    if subtype == "Widget" || subtype == "Popup" || subtype == "Link" || subtype.isEmpty {
      return nil
    }

    let meta = extractLadderMeta(from: annot) ?? [:]

    var kind: String
    if let metaKind = meta["kind"] as? String, !metaKind.isEmpty {
      kind = metaKind
    } else {
      switch subtype {
      case "Highlight": kind = "highlight"
      case "Underline": kind = "underline"
      case "StrikeOut": kind = "strikeout"
      case "FreeText": kind = "freetext"
      case "Text": kind = "note"
      case "Ink": kind = "ink"
      case "Line":
        let hasArrow = annot.endLineStyle == .closedArrow || annot.endLineStyle == .openArrow ||
                       annot.startLineStyle == .closedArrow || annot.startLineStyle == .openArrow
        kind = hasArrow ? "arrow" : "line"
      case "Square": kind = "rect"
      case "Circle": kind = "oval"
      case "Stamp": kind = "stamp"
      case "Redact": kind = "redact"
      default:
        return nil
      }
    }

    let nm = (annot.value(forAnnotationKey: .name) as? String) ?? ""
    let id = (meta["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (nm.isEmpty ? "a_\(pageIndex)_\(ordinal)" : nm)
    let bounds = annot.bounds

    var quads = extractQuads(from: annot)
    if let metaQuads = meta["quads"] as? [[Double]], !metaQuads.isEmpty {
      quads = metaQuads
    }

    var strokes = extractStrokes(from: annot)
    if let metaStrokes = meta["strokes"] as? [[[Double]]], !metaStrokes.isEmpty {
      strokes = metaStrokes
    }

    var linePoints: [Double] = [0.0, 0.0, 0.0, 0.0]
    if let metaLP = meta["line_points"] as? [Double], metaLP.count == 4 {
      linePoints = metaLP
    } else if kind == "line" || kind == "arrow" {
      let ox = Double(bounds.origin.x)
      let oy = Double(bounds.origin.y)
      linePoints = [
        Double(annot.startPoint.x) + ox,
        Double(annot.startPoint.y) + oy,
        Double(annot.endPoint.x) + ox,
        Double(annot.endPoint.y) + oy
      ]
    }

    var colorHex: String
    var fillColorHex: String
    if kind == "freetext" {
      colorHex = colorToHex(annot.fontColor)
      if colorHex.isEmpty { colorHex = "#000000" }
      fillColorHex = colorToHex(annot.color)
    } else {
      colorHex = colorToHex(annot.color)
      if colorHex.isEmpty { colorHex = "#ffeb3b" }
      fillColorHex = colorToHex(annot.interiorColor)
    }
    if let mc = meta["color"] as? String, !mc.isEmpty { colorHex = mc }
    if let mfc = meta["fill_color"] as? String { fillColorHex = mfc }

    var strokeWidth = Double(annot.border?.lineWidth ?? 2.0)
    if let msw = (meta["stroke_width"] as? NSNumber)?.doubleValue { strokeWidth = msw }

    var opacity = (annot.value(forAnnotationKey: caOpacityKey) as? NSNumber)?.doubleValue ?? 1.0
    if let mop = (meta["opacity"] as? NSNumber)?.doubleValue { opacity = mop }

    var fontName = annot.font?.fontName ?? "Helvetica"
    if let mfn = meta["font_name"] as? String, !mfn.isEmpty { fontName = mfn }

    var fontSize = Double(annot.font?.pointSize ?? 12.0)
    if let mfs = (meta["font_size"] as? NSNumber)?.doubleValue { fontSize = mfs }

    var align = alignToString(annot.alignment)
    if let mal = meta["align"] as? String, !mal.isEmpty { align = mal }

    var text = annot.contents ?? ""
    if let mt = meta["text"] as? String { text = mt }

    var stampLabel = annot.stampName ?? ""
    if let msl = meta["stamp_label"] as? String { stampLabel = msl }

    let imagePath = (meta["image_path"] as? String) ?? ""

    var author = annot.userName ?? ""
    if let mau = meta["author"] as? String, !mau.isEmpty { author = mau }

    var created = (annot.value(forAnnotationKey: creationDateKey) as? String) ?? ""
    if let mcr = meta["created"] as? String { created = mcr }

    var modified = isoDate(annot.modificationDate)
    if let mmod = meta["modified"] as? String, !mmod.isEmpty { modified = mmod }

    return [
      "id": id,
      "kind": kind,
      "page": pageIndex,
      "rect": rectToArray(bounds),
      "quads": quads,
      "text": text,
      "color": colorHex,
      "fill_color": fillColorHex,
      "stroke_width": strokeWidth,
      "opacity": opacity,
      "font_name": fontName,
      "font_size": fontSize,
      "align": align,
      "strokes": strokes,
      "line_points": linePoints,
      "stamp_label": stampLabel,
      "image_path": imagePath,
      "author": author,
      "created": created,
      "modified": modified
    ]
  }

  // -------------------------------------------------------------------------
  // Outline Helper
  // -------------------------------------------------------------------------

  static func walkOutline(_ node: PDFOutline, doc: PDFDocument) -> [[String: Any]] {
    var result: [[String: Any]] = []
    for i in 0..<node.numberOfChildren {
      guard let child = node.child(at: i) else { continue }
      let title = child.label ?? ""
      var pageNum = 1
      if let destPage = child.destination?.page {
        let idx = doc.index(for: destPage)
        if idx != NSNotFound { pageNum = idx + 1 }
      } else if let goTo = child.action as? PDFActionGoTo, let destPage = goTo.destination.page {
        let idx = doc.index(for: destPage)
        if idx != NSNotFound { pageNum = idx + 1 }
      }
      let children = walkOutline(child, doc: doc)
      result.append([
        "title": title,
        "page": pageNum,
        "children": children
      ])
    }
    return result
  }

  // -------------------------------------------------------------------------
  // Subcommand 1: inspect
  // -------------------------------------------------------------------------

  static func cmdInspect(_ rawArgs: [String]) {
    let parsed = parseArgs(rawArgs, valuedFlags: ["--password"])
    guard let pdfPath = parsed.positionals.first else {
      fail("Usage: inspect <pdf> [--password <pw>]")
    }
    let doc = loadPDF(pdfPath, password: parsed.options["--password"], allowLocked: true)
    let attrs = doc.documentAttributes ?? [:]
    let title = (attrs[PDFDocumentAttribute.titleAttribute] as? String) ?? ""
    let author = (attrs[PDFDocumentAttribute.authorAttribute] as? String) ?? ""

    if doc.isLocked {
      emitJSON([
        "title": title,
        "author": author,
        "encrypted": doc.isEncrypted,
        "locked": true,
        "pages": [] as [Any],
        "fields": [] as [Any],
        "annotations": [] as [Any],
        "outline": [] as [Any],
        "page_texts": [] as [String]
      ])
      return
    }

    var pagesOut: [[String: Any]] = []
    var fieldsOut: [[String: Any]] = []
    var annotsOut: [[String: Any]] = []
    var pageTextsOut: [String] = []

    for i in 0..<doc.pageCount {
      guard let page = doc.page(at: i) else { continue }
      let pageNum = i + 1
      let crop = page.bounds(for: .cropBox)
      pagesOut.append([
        "index": pageNum,
        "width": Double(crop.size.width),
        "height": Double(crop.size.height),
        "rotation": normalizeRotation(page.rotation),
        "crop_box": rectToArray(crop)
      ])
      pageTextsOut.append(page.string ?? "")

      var widgetOrd = 0
      var annotOrd = 0
      for annot in page.annotations {
        let subtype = cleanSubtype(annot.type)
        if subtype == "Widget" {
          widgetOrd += 1
          fieldsOut.append(inspectWidget(annot, pageIndex: pageNum, ordinal: widgetOrd))
        } else {
          annotOrd += 1
          if let item = inspectAnnotation(annot, pageIndex: pageNum, ordinal: annotOrd) {
            annotsOut.append(item)
          }
        }
      }
    }

    let outlineOut = doc.outlineRoot.map { walkOutline($0, doc: doc) } ?? []

    emitJSON([
      "title": title,
      "author": author,
      "encrypted": doc.isEncrypted,
      "locked": doc.isLocked,
      "pages": pagesOut,
      "fields": fieldsOut,
      "annotations": annotsOut,
      "outline": outlineOut,
      "page_texts": pageTextsOut
    ])
  }

  // -------------------------------------------------------------------------
  // Subcommand 2: text
  // -------------------------------------------------------------------------

  static func cmdText(_ rawArgs: [String]) {
    let parsed = parseArgs(rawArgs, valuedFlags: ["--password"])
    guard parsed.positionals.count >= 2, let pageNum = Int(parsed.positionals[1]) else {
      fail("Usage: text <pdf> <page> [--password <pw>]")
    }
    let doc = loadPDF(parsed.positionals[0], password: parsed.options["--password"])
    let page = getPage(doc, oneBased: pageNum)
    let fullText = page.string ?? ""

    var spans: [[String: Any]] = []
    if let fullSel = page.selection(for: page.bounds(for: .cropBox)) {
      for lineSel in fullSel.selectionsByLine() {
        let str = lineSel.string ?? ""
        if str.isEmpty { continue }
        let bounds = lineSel.bounds(for: page)
        if bounds.isEmpty { continue }

        var fontName = ""
        var fontSize = 12.0
        var colorHex = "#000000"

        if let attr = lineSel.attributedString, attr.length > 0 {
          let runAttrs = attr.attributes(at: 0, effectiveRange: nil)
          if let font = runAttrs[.font] as? NSFont {
            fontName = font.fontName
            fontSize = Double(font.pointSize)
          }
          if let fg = runAttrs[.foregroundColor] as? NSColor {
            let h = colorToHex(fg)
            if !h.isEmpty { colorHex = h }
          }
        }

        spans.append([
          "page": pageNum,
          "rect": rectToArray(bounds),
          "text": str,
          "font_name": fontName,
          "font_size": fontSize,
          "color": colorHex
        ])
      }
    }

    emitJSON([
      "text": fullText,
      "spans": spans
    ])
  }

  // -------------------------------------------------------------------------
  // Subcommand 3: search
  // -------------------------------------------------------------------------

  static func makeSnippet(pageText: String, match: String) -> String {
    guard !match.isEmpty else { return "" }
    let normalized = pageText.replacingOccurrences(of: "\r\n", with: " ")
      .replacingOccurrences(of: "\n", with: " ")
      .replacingOccurrences(of: "\r", with: " ")
    guard let range = normalized.range(of: match, options: .caseInsensitive) else {
      return match
    }
    let start = normalized.index(range.lowerBound, offsetBy: -30, limitedBy: normalized.startIndex) ?? normalized.startIndex
    let end = normalized.index(range.upperBound, offsetBy: 30, limitedBy: normalized.endIndex) ?? normalized.endIndex
    return String(normalized[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func cmdSearch(_ rawArgs: [String]) {
    let parsed = parseArgs(rawArgs, valuedFlags: ["--password"])
    guard parsed.positionals.count >= 2 else {
      fail("Usage: search <pdf> <query> [--password <pw>]")
    }
    let doc = loadPDF(parsed.positionals[0], password: parsed.options["--password"])
    let query = parsed.positionals[1]
    if query.isEmpty {
      emitJSON([] as [Any])
      return
    }
    let matches = doc.findString(query, withOptions: .caseInsensitive)
    var hits: [[String: Any]] = []
    for sel in matches {
      guard let page = sel.pages.first else { continue }
      let idx = doc.index(for: page)
      if idx == NSNotFound { continue }
      let pageNum = idx + 1

      var quads: [[Double]] = []
      for lineSel in sel.selectionsByLine() {
        let r = lineSel.bounds(for: page)
        if !r.isEmpty {
          quads.append(rectToArray(r))
        }
      }
      if quads.isEmpty {
        let r = sel.bounds(for: page)
        if !r.isEmpty {
          quads.append(rectToArray(r))
        }
      }

      let matchText = sel.string ?? query
      let snippet = makeSnippet(pageText: page.string ?? "", match: matchText)
      hits.append([
        "page": pageNum,
        "quads": quads,
        "snippet": snippet
      ])
    }
    emitJSON(hits)
  }

  // -------------------------------------------------------------------------
  // Subcommand 4: select
  // -------------------------------------------------------------------------

  static func cmdSelect(_ rawArgs: [String]) {
    let parsed = parseArgs(rawArgs, valuedFlags: ["--password"])
    guard parsed.positionals.count >= 6,
          let pageNum = Int(parsed.positionals[1]),
          let x1 = Double(parsed.positionals[2]),
          let y1 = Double(parsed.positionals[3]),
          let x2 = Double(parsed.positionals[4]),
          let y2 = Double(parsed.positionals[5]) else {
      fail("Usage: select <pdf> <page> <x1> <y1> <x2> <y2> [--password <pw>]")
    }
    let doc = loadPDF(parsed.positionals[0], password: parsed.options["--password"])
    let page = getPage(doc, oneBased: pageNum)
    guard let sel = page.selection(from: NSPoint(x: x1, y: y1), to: NSPoint(x: x2, y: y2)) else {
      emitJSON(["text": "", "quads": [] as [Any]])
      return
    }
    var quads: [[Double]] = []
    for lineSel in sel.selectionsByLine() {
      let r = lineSel.bounds(for: page)
      if !r.isEmpty { quads.append(rectToArray(r)) }
    }
    if quads.isEmpty {
      let r = sel.bounds(for: page)
      if !r.isEmpty { quads.append(rectToArray(r)) }
    }
    emitJSON([
      "text": sel.string ?? "",
      "quads": quads
    ])
  }

  // -------------------------------------------------------------------------
  // Subcommand 5: save
  // -------------------------------------------------------------------------

  static func buildAnnotation(from spec: [String: Any]) -> PDFAnnotation? {
    let kind = (spec["kind"] as? String) ?? "freetext"
    let id = (spec["id"] as? String) ?? ""
    var rect = arrayToRect(spec["rect"]) ?? CGRect(x: 0, y: 0, width: 100, height: 24)
    let text = (spec["text"] as? String) ?? ""
    let colorHex = (spec["color"] as? String) ?? "#ffeb3b"
    let fillColorHex = (spec["fill_color"] as? String) ?? ""
    let strokeWidth = (spec["stroke_width"] as? NSNumber)?.doubleValue ?? 2.0
    let opacity = (spec["opacity"] as? NSNumber)?.doubleValue ?? 1.0
    let fontName = (spec["font_name"] as? String) ?? "Helvetica"
    let fontSize = (spec["font_size"] as? NSNumber)?.doubleValue ?? 12.0
    let alignStr = (spec["align"] as? String) ?? "left"
    let stampLabel = (spec["stamp_label"] as? String) ?? ""
    let imagePath = (spec["image_path"] as? String) ?? ""
    let author = (spec["author"] as? String) ?? ""
    let created = (spec["created"] as? String) ?? ""
    let modified = (spec["modified"] as? String) ?? ""

    var quads: [[Double]] = []
    if let rawQuads = spec["quads"] as? [Any] {
      for q in rawQuads {
        if let arr = q as? [Any], arr.count == 4 {
          let nums = arr.compactMap { ($0 as? NSNumber)?.doubleValue }
          if nums.count == 4 { quads.append(nums) }
        }
      }
    }

    var strokes: [[[Double]]] = []
    if let rawStrokes = spec["strokes"] as? [Any] {
      for s in rawStrokes {
        if let pts = s as? [Any] {
          var stroke: [[Double]] = []
          for pt in pts {
            if let pair = pt as? [Any], pair.count == 2,
               let px = (pair[0] as? NSNumber)?.doubleValue,
               let py = (pair[1] as? NSNumber)?.doubleValue {
              stroke.append([px, py])
            }
          }
          if !stroke.isEmpty { strokes.append(stroke) }
        }
      }
    }

    var linePoints: [Double] = [0, 0, 0, 0]
    if let rawLP = spec["line_points"] as? [Any], rawLP.count == 4 {
      let nums = rawLP.compactMap { ($0 as? NSNumber)?.doubleValue }
      if nums.count == 4 { linePoints = nums }
    }

    // Ensure non-degenerate bounds for quads / strokes / line_points if rect is empty
    if rect.width <= 0 || rect.height <= 0 {
      if !quads.isEmpty {
        var u = CGRect.null
        for q in quads { u = u.union(CGRect(x: q[0], y: q[1], width: q[2], height: q[3])) }
        if !u.isNull { rect = u }
      } else if !strokes.isEmpty {
        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity
        for s in strokes {
          for p in s {
            minX = min(minX, p[0]); maxX = max(maxX, p[0])
            minY = min(minY, p[1]); maxY = max(maxY, p[1])
          }
        }
        if minX.isFinite {
          let pad = max(2.0, strokeWidth)
          rect = CGRect(x: minX - pad, y: minY - pad, width: max(4.0, maxX - minX + 2 * pad), height: max(4.0, maxY - minY + 2 * pad))
        }
      } else if kind == "line" || kind == "arrow" {
        let pad = max(4.0, strokeWidth * 2.0)
        let minX = min(linePoints[0], linePoints[2]) - pad
        let minY = min(linePoints[1], linePoints[3]) - pad
        let maxX = max(linePoints[0], linePoints[2]) + pad
        let maxY = max(linePoints[1], linePoints[3]) + pad
        rect = CGRect(x: minX, y: minY, width: max(8.0, maxX - minX), height: max(8.0, maxY - minY))
      } else {
        rect = CGRect(x: rect.origin.x, y: rect.origin.y, width: max(12.0, rect.width), height: max(12.0, rect.height))
      }
    }

    let fgColor = hexToColor(colorHex, alpha: CGFloat(opacity)) ?? NSColor.yellow
    let bgColor = hexToColor(fillColorHex, alpha: CGFloat(opacity))

    let annot: PDFAnnotation
    switch kind {
    case "highlight", "underline", "strikeout":
      let sub: PDFAnnotationSubtype = (kind == "highlight") ? .highlight : (kind == "underline" ? .underline : .strikeOut)
      annot = PDFAnnotation(bounds: rect, forType: sub, withProperties: nil)
      annot.color = fgColor
      let useQuads = quads.isEmpty ? [rectToArray(rect)] : quads
      var quadValues: [NSValue] = []
      let ox = rect.origin.x
      let oy = rect.origin.y
      for q in useQuads {
        let x0 = CGFloat(q[0]) - ox
        let y0 = CGFloat(q[1]) - oy
        let x1 = CGFloat(q[0] + q[2]) - ox
        let y1 = CGFloat(q[1] + q[3]) - oy
        // Z-order: upper-left, upper-right, lower-left, lower-right
        quadValues.append(NSValue(point: NSPoint(x: x0, y: y1)))
        quadValues.append(NSValue(point: NSPoint(x: x1, y: y1)))
        quadValues.append(NSValue(point: NSPoint(x: x0, y: y0)))
        quadValues.append(NSValue(point: NSPoint(x: x1, y: y0)))
      }
      annot.quadrilateralPoints = quadValues
      if !text.isEmpty { annot.contents = text }

    case "freetext":
      annot = PDFAnnotation(bounds: rect, forType: .freeText, withProperties: nil)
      annot.contents = text
      annot.font = NSFont(name: fontName, size: CGFloat(max(4.0, fontSize))) ?? NSFont.systemFont(ofSize: CGFloat(max(4.0, fontSize)))
      annot.fontColor = hexToColor(colorHex, alpha: CGFloat(opacity)) ?? NSColor.black
      annot.color = bgColor ?? NSColor.clear
      annot.alignment = stringToAlign(alignStr)
      let border = PDFBorder()
      border.lineWidth = 0.0
      annot.border = border

    case "note":
      annot = PDFAnnotation(bounds: rect, forType: .text, withProperties: nil)
      annot.contents = text
      annot.color = fgColor
      annot.iconType = .note

    case "ink", "signature":
      annot = PDFAnnotation(bounds: rect, forType: .ink, withProperties: nil)
      annot.color = fgColor
      let border = PDFBorder()
      border.lineWidth = CGFloat(max(0.5, strokeWidth))
      annot.border = border
      let ox = rect.origin.x
      let oy = rect.origin.y
      for s in strokes {
        guard !s.isEmpty else { continue }
        let bp = NSBezierPath()
        bp.lineWidth = CGFloat(max(0.5, strokeWidth))
        bp.move(to: NSPoint(x: CGFloat(s[0][0]) - ox, y: CGFloat(s[0][1]) - oy))
        if s.count == 1 {
          bp.line(to: NSPoint(x: CGFloat(s[0][0]) - ox + 0.5, y: CGFloat(s[0][1]) - oy + 0.5))
        } else {
          for p in s.dropFirst() {
            bp.line(to: NSPoint(x: CGFloat(p[0]) - ox, y: CGFloat(p[1]) - oy))
          }
        }
        annot.add(bp)
      }
      if !text.isEmpty { annot.contents = text }

    case "line", "arrow":
      annot = PDFAnnotation(bounds: rect, forType: .line, withProperties: nil)
      annot.color = fgColor
      let border = PDFBorder()
      border.lineWidth = CGFloat(max(0.5, strokeWidth))
      annot.border = border
      let ox = rect.origin.x
      let oy = rect.origin.y
      annot.startPoint = NSPoint(x: CGFloat(linePoints[0]) - ox, y: CGFloat(linePoints[1]) - oy)
      annot.endPoint = NSPoint(x: CGFloat(linePoints[2]) - ox, y: CGFloat(linePoints[3]) - oy)
      annot.startLineStyle = .none
      annot.endLineStyle = (kind == "arrow") ? .closedArrow : .none
      if !text.isEmpty { annot.contents = text }

    case "rect", "redact":
      annot = PDFAnnotation(bounds: rect, forType: .square, withProperties: nil)
      annot.color = fgColor
      if kind == "redact" {
        annot.interiorColor = fgColor
      } else if let bg = bgColor {
        annot.interiorColor = bg
      }
      let border = PDFBorder()
      border.lineWidth = CGFloat(kind == "redact" ? 0.0 : max(0.5, strokeWidth))
      annot.border = border
      if !text.isEmpty { annot.contents = text }

    case "oval":
      annot = PDFAnnotation(bounds: rect, forType: .circle, withProperties: nil)
      annot.color = fgColor
      if let bg = bgColor { annot.interiorColor = bg }
      let border = PDFBorder()
      border.lineWidth = CGFloat(max(0.5, strokeWidth))
      annot.border = border
      if !text.isEmpty { annot.contents = text }

    case "stamp":
      let stampAnnot = LadderStampAnnotation(bounds: rect, forType: .stamp, withProperties: nil)
      stampAnnot.stampText = stampLabel.isEmpty ? (text.isEmpty ? "STAMP" : text) : stampLabel
      stampAnnot.badgeColor = fgColor
      stampAnnot.stampName = stampAnnot.stampText
      stampAnnot.color = fgColor
      if !text.isEmpty { stampAnnot.contents = text }
      annot = stampAnnot

    case "image":
      let imgAnnot = LadderImageAnnotation(bounds: rect, forType: .stamp, withProperties: nil)
      if !imagePath.isEmpty, FileManager.default.fileExists(atPath: imagePath),
         let nsImg = NSImage(contentsOfFile: imagePath),
         let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        imgAnnot.cgImage = cgImg
      }
      imgAnnot.color = fgColor
      if !text.isEmpty { imgAnnot.contents = text }
      annot = imgAnnot

    case "check":
      annot = PDFAnnotation(bounds: rect, forType: .ink, withProperties: nil)
      annot.color = fgColor
      let border = PDFBorder()
      border.lineWidth = CGFloat(max(1.5, strokeWidth))
      annot.border = border
      let w = rect.width
      let h = rect.height
      let bp = NSBezierPath()
      bp.move(to: NSPoint(x: w * 0.15, y: h * 0.48))
      bp.line(to: NSPoint(x: w * 0.42, y: h * 0.18))
      bp.line(to: NSPoint(x: w * 0.88, y: h * 0.85))
      annot.add(bp)

    case "cross":
      annot = PDFAnnotation(bounds: rect, forType: .ink, withProperties: nil)
      annot.color = fgColor
      let border = PDFBorder()
      border.lineWidth = CGFloat(max(1.5, strokeWidth))
      annot.border = border
      let w = rect.width
      let h = rect.height
      let bp1 = NSBezierPath()
      bp1.move(to: NSPoint(x: w * 0.15, y: h * 0.15))
      bp1.line(to: NSPoint(x: w * 0.85, y: h * 0.85))
      annot.add(bp1)
      let bp2 = NSBezierPath()
      bp2.move(to: NSPoint(x: w * 0.85, y: h * 0.15))
      bp2.line(to: NSPoint(x: w * 0.15, y: h * 0.85))
      annot.add(bp2)

    case "dot":
      annot = PDFAnnotation(bounds: rect, forType: .circle, withProperties: nil)
      annot.color = fgColor
      annot.interiorColor = fgColor
      let border = PDFBorder()
      border.lineWidth = 1.0
      annot.border = border

    default:
      annot = PDFAnnotation(bounds: rect, forType: .freeText, withProperties: nil)
      annot.contents = text
      annot.fontColor = fgColor
    }

    if !id.isEmpty {
      annot.setValue(id, forAnnotationKey: .name)
    }
    if !author.isEmpty {
      annot.userName = author
    }
    if !created.isEmpty {
      annot.setValue(created, forAnnotationKey: creationDateKey)
    }
    if let modDate = parseISODate(modified) {
      annot.modificationDate = modDate
    }
    if opacity < 0.999 {
      annot.setValue(NSNumber(value: opacity), forAnnotationKey: caOpacityKey)
    }
    annot.shouldDisplay = true
    annot.shouldPrint = true

    // Store compact Ladder metadata for lossless round-tripping
    var meta: [String: Any] = [
      "id": id,
      "kind": kind,
      "color": colorHex,
      "fill_color": fillColorHex,
      "stroke_width": strokeWidth,
      "opacity": opacity,
      "font_name": fontName,
      "font_size": fontSize,
      "align": alignStr,
      "stamp_label": stampLabel,
      "image_path": imagePath,
      "author": author,
      "created": created,
      "modified": modified
    ]
    if !text.isEmpty { meta["text"] = text }
    if !quads.isEmpty { meta["quads"] = quads }
    if !strokes.isEmpty { meta["strokes"] = strokes }
    if kind == "line" || kind == "arrow" { meta["line_points"] = linePoints }
    attachLadderMeta(meta, to: annot)

    return annot
  }

  static func rectCenterDistance(_ a: CGRect, _ b: CGRect) -> CGFloat {
    hypot(a.midX - b.midX, a.midY - b.midY)
  }

  static func cmdSave(_ rawArgs: [String]) {
    let parsed = parseArgs(rawArgs, valuedFlags: ["--password"])
    guard parsed.positionals.count >= 3 else {
      fail("Usage: save <in.pdf> <out.pdf> <ops.json> [--password <pw>]")
    }
    let inPath = parsed.positionals[0]
    let outPath = parsed.positionals[1]
    let opsPath = parsed.positionals[2]
    let password = parsed.options["--password"]

    guard FileManager.default.fileExists(atPath: opsPath) else {
      exitNotFound(opsPath)
    }
    let opsData: Data
    do {
      opsData = try Data(contentsOf: URL(fileURLWithPath: opsPath))
    } catch {
      fail("Could not read ops JSON: \(error.localizedDescription)")
    }
    guard let ops = try? JSONSerialization.jsonObject(with: opsData) as? [String: Any] else {
      fail("Invalid ops JSON in \(opsPath)")
    }

    let inDoc = loadPDF(inPath, password: password)

    // Cache of loaded source documents by path. When the same source page is
    // referenced more than once, reload a fresh PDFDocument to avoid page aliasing.
    var sourceDocs: [String: PDFDocument] = [inPath: inDoc]
    var usedPageKeys = Set<String>()

    func fetchPage(sourcePath: String, oneBasedIndex: Int) -> PDFPage {
      let path = sourcePath.isEmpty ? inPath : sourcePath
      let key = "\(path)#\(oneBasedIndex)"
      if usedPageKeys.contains(key) {
        let freshDoc = loadPDF(path, password: path == inPath ? password : nil)
        return getPage(freshDoc, oneBased: oneBasedIndex)
      }
      usedPageKeys.insert(key)
      let doc: PDFDocument
      if let cached = sourceDocs[path] {
        doc = cached
      } else {
        doc = loadPDF(path, password: nil)
        sourceDocs[path] = doc
      }
      return getPage(doc, oneBased: oneBasedIndex)
    }

    let outDoc = PDFDocument()
    let pageSpecs = (ops["pages"] as? [[String: Any]]) ?? []
    var sourceToOutPage: [Int: PDFPage] = [:]

    if pageSpecs.isEmpty {
      for i in 0..<inDoc.pageCount {
        let page = fetchPage(sourcePath: inPath, oneBasedIndex: i + 1)
        outDoc.insert(page, at: i)
        sourceToOutPage[i + 1] = page
      }
    } else {
      for (i, pSpec) in pageSpecs.enumerated() {
        let isBlank = (pSpec["blank"] as? Bool) ?? false
        let srcIdx = (pSpec["source_index"] as? NSNumber)?.intValue ?? 0
        let srcPath = (pSpec["source_path"] as? String) ?? ""
        let width = CGFloat((pSpec["width"] as? NSNumber)?.doubleValue ?? 612.0)
        let height = CGFloat((pSpec["height"] as? NSNumber)?.doubleValue ?? 792.0)
        let rotation = normalizeRotation((pSpec["rotation"] as? NSNumber)?.intValue ?? 0)

        let page: PDFPage
        if isBlank || srcIdx <= 0 {
          page = makeBlankPage(width: width, height: height)
        } else {
          page = fetchPage(sourcePath: srcPath, oneBasedIndex: srcIdx)
          if srcPath.isEmpty {
            sourceToOutPage[srcIdx] = page
          }
        }
        page.rotation = rotation
        if let crop = arrayToRect(pSpec["crop_box"]), crop.width > 0 && crop.height > 0 {
          page.setBounds(crop, for: .cropBox)
        }
        outDoc.insert(page, at: i)
      }
    }

    // Preserve/update document metadata
    var outAttrs = inDoc.documentAttributes ?? [:]
    if let t = ops["title"] as? String, !t.isEmpty {
      outAttrs[PDFDocumentAttribute.titleAttribute] = t
    }
    if let a = ops["author"] as? String, !a.isEmpty {
      outAttrs[PDFDocumentAttribute.authorAttribute] = a
    }
    outDoc.documentAttributes = outAttrs

    // Rebuild outline if present on inDoc
    if let inRoot = inDoc.outlineRoot, inRoot.numberOfChildren > 0 {
      func cloneOutline(_ src: PDFOutline) -> PDFOutline {
        let dst = PDFOutline()
        dst.label = src.label
        if let srcPage = src.destination?.page {
          let origIdx = inDoc.index(for: srcPage)
          if origIdx != NSNotFound, let mapped = sourceToOutPage[origIdx + 1] {
            dst.destination = PDFDestination(page: mapped, at: src.destination?.point ?? CGPoint(x: 0, y: mapped.bounds(for: .cropBox).height))
          }
        }
        for i in 0..<src.numberOfChildren {
          if let child = src.child(at: i) {
            dst.insertChild(cloneOutline(child), at: dst.numberOfChildren)
          }
        }
        return dst
      }
      outDoc.outlineRoot = cloneOutline(inRoot)
    }

    // Replace non-widget annotations BEFORE materializing filled synthetic fields
    if let annotSpecs = ops["annotations"] as? [[String: Any]] {
      for i in 0..<outDoc.pageCount {
        guard let page = outDoc.page(at: i) else { continue }
        let toRemove = page.annotations.filter { cleanSubtype($0.type) != "Widget" }
        for old in toRemove {
          page.removeAnnotation(old)
        }
      }

      for spec in annotSpecs {
        let pageNum = (spec["page"] as? NSNumber)?.intValue ?? 1
        guard pageNum >= 1 && pageNum <= outDoc.pageCount, let page = outDoc.page(at: pageNum - 1) else { continue }
        if let annot = buildAnnotation(from: spec) {
          page.addAnnotation(annot)
        }
      }
    }

    // Update AcroForm fields in-place + materialize filled synthetic fields
    if let fieldSpecs = ops["fields"] as? [[String: Any]] {
      var byPage: [Int: [[String: Any]]] = [:]
      for f in fieldSpecs {
        let p = (f["page"] as? NSNumber)?.intValue ?? 1
        byPage[p, default: []].append(f)
      }

      for (pageNum, fields) in byPage {
        guard pageNum >= 1 && pageNum <= outDoc.pageCount, let page = outDoc.page(at: pageNum - 1) else { continue }
        let widgets = page.annotations.filter { cleanSubtype($0.type) == "Widget" }
        var usedWidgetIndices = Set<Int>()

        for f in fields {
          let synthetic = (f["synthetic"] as? Bool) ?? false
          let kind = (f["kind"] as? String) ?? "text"
          let value = (f["value"] as? String) ?? ""
          let checked = (f["checked"] as? Bool) ?? false
          let onState = (f["on_state"] as? String) ?? "Yes"
          let fName = (f["name"] as? String) ?? ""
          let fId = (f["id"] as? String) ?? ""
          let fRect = arrayToRect(f["rect"]) ?? .zero

          if synthetic {
            // Write filled synthetic flat-form fields as standard annotations
            if (kind == "checkbox" || kind == "radio") && checked {
              if let mark = buildAnnotation(from: [
                "id": fId,
                "kind": "check",
                "rect": rectToArray(fRect),
                "color": "#000000",
                "stroke_width": 2.0
              ]) {
                page.addAnnotation(mark)
              }
            } else if !value.isEmpty {
              let fontSize = max(9.0, min(14.0, Double(fRect.height) * 0.65))
              if let ft = buildAnnotation(from: [
                "id": fId,
                "kind": "freetext",
                "rect": rectToArray(fRect),
                "text": value,
                "color": "#000000",
                "fill_color": "",
                "font_name": "Helvetica",
                "font_size": fontSize
              ]) {
                page.addAnnotation(ft)
              }
            }
            continue
          }

          // Match native widget on this page
          var matchedIdx: Int? = nil

          // 1. Exact /NM match
          if !fId.isEmpty {
            for (wi, w) in widgets.enumerated() where !usedWidgetIndices.contains(wi) {
              if let nm = w.value(forAnnotationKey: .name) as? String, nm == fId {
                matchedIdx = wi
                break
              }
            }
          }

          // 2. For radio: match name + on_state (or closest rect with same name)
          if matchedIdx == nil && kind == "radio" && !fName.isEmpty {
            var bestIdx: Int? = nil
            var bestDist = CGFloat.infinity
            for (wi, w) in widgets.enumerated() where !usedWidgetIndices.contains(wi) {
              guard (w.fieldName ?? "") == fName else { continue }
              if widgetOnState(w) == onState {
                bestIdx = wi
                break
              }
              let d = rectCenterDistance(w.bounds, fRect)
              if d < bestDist {
                bestDist = d
                bestIdx = wi
              }
            }
            matchedIdx = bestIdx
          }

          // 3. Match by fieldName + closest rect
          if matchedIdx == nil && !fName.isEmpty {
            var bestIdx: Int? = nil
            var bestDist = CGFloat.infinity
            for (wi, w) in widgets.enumerated() where !usedWidgetIndices.contains(wi) {
              guard (w.fieldName ?? "") == fName else { continue }
              let d = rectCenterDistance(w.bounds, fRect)
              if d < bestDist {
                bestDist = d
                bestIdx = wi
              }
            }
            matchedIdx = bestIdx
          }

          // 4. Fallback: closest rect within 10pt
          if matchedIdx == nil && !fRect.isEmpty {
            var bestIdx: Int? = nil
            var bestDist: CGFloat = 10.0
            for (wi, w) in widgets.enumerated() where !usedWidgetIndices.contains(wi) {
              let d = rectCenterDistance(w.bounds, fRect)
              if d < bestDist {
                bestDist = d
                bestIdx = wi
              }
            }
            matchedIdx = bestIdx
          }

          guard let wi = matchedIdx else { continue }
          usedWidgetIndices.insert(wi)
          let widget = widgets[wi]

          // Remove stale appearance stream so PDFKit regenerates cleanly
          widget.removeValue(forAnnotationKey: .appearanceDictionary)
          switch kind {
          case "text", "choice":
            widget.widgetStringValue = value
          case "checkbox", "radio":
            if !onState.isEmpty && onState != "Off" {
              widget.buttonWidgetStateString = onState
              widget.setValue([onState], forAnnotationKey: .widgetOptions)
            }
            widget.buttonWidgetState = checked ? .onState : .offState
          case "signature":
            if !value.isEmpty {
              widget.widgetStringValue = value
              widget.contents = value
            }
          default:
            break
          }
          widget.shouldDisplay = true
          widget.shouldPrint = true
        }
      }
    }

    // Write options (encryption / password removal)
    let removePassword = (ops["remove_password"] as? Bool) ?? false
    let userPW = (ops["user_password"] as? String) ?? ""
    let ownerPW = (ops["owner_password"] as? String) ?? ""
    var writeOpts: [PDFDocumentWriteOption: Any] = [:]
    if !removePassword && (!userPW.isEmpty || !ownerPW.isEmpty) {
      if !userPW.isEmpty {
        writeOpts[.userPasswordOption] = userPW
      }
      writeOpts[.ownerPasswordOption] = ownerPW.isEmpty ? userPW : ownerPW
    }

    atomicWrite(to: outPath) { tmpURL in
      let ok = writeOpts.isEmpty ? outDoc.write(to: tmpURL) : outDoc.write(to: tmpURL, withOptions: writeOpts)
      if !ok {
        throw NSError(domain: "PDFBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "PDFDocument.write returned false"])
      }
    }

    emitJSON(["ok": true, "pages": outDoc.pageCount])
  }

  // -------------------------------------------------------------------------
  // Subcommand 6: flatten
  // -------------------------------------------------------------------------

  static func cmdFlatten(_ rawArgs: [String]) {
    let parsed = parseArgs(rawArgs, valuedFlags: ["--password"])
    guard parsed.positionals.count >= 2 else {
      fail("Usage: flatten <in.pdf> <out.pdf> [--password <pw>]")
    }
    let doc = loadPDF(parsed.positionals[0], password: parsed.options["--password"])
    let outPath = parsed.positionals[1]

    atomicWrite(to: outPath) { tmpURL in
      guard let ctx = CGContext(tmpURL as CFURL, mediaBox: nil, nil) else {
        throw NSError(domain: "PDFBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not create CGPDFContext"])
      }
      for i in 0..<doc.pageCount {
        guard let page = doc.page(at: i) else { continue }
        let disp = displayedSize(of: page)
        var mediaBox = CGRect(origin: .zero, size: disp)
        ctx.beginPage(mediaBox: &mediaBox)
        ctx.saveGState()
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(mediaBox)
        page.displaysAnnotations = true
        page.draw(with: .cropBox, to: ctx)
        ctx.restoreGState()
        ctx.endPage()
      }
      ctx.closePDF()
    }

    emitJSON(["ok": true, "pages": doc.pageCount])
  }

  // -------------------------------------------------------------------------
  // Subcommand 7: extract
  // -------------------------------------------------------------------------

  static func parsePagesCSV(_ csv: String, maxPage: Int) -> [Int] {
    let parts = csv.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    var out: [Int] = []
    for part in parts {
      guard let n = Int(part), n >= 1 && n <= maxPage else {
        fail("Invalid page number '\(part)' (valid range: 1..\(maxPage))")
      }
      out.append(n)
    }
    if out.isEmpty {
      fail("No page numbers specified")
    }
    return out
  }

  static func cmdExtract(_ rawArgs: [String]) {
    let parsed = parseArgs(rawArgs, valuedFlags: ["--password"])
    guard parsed.positionals.count >= 3 else {
      fail("Usage: extract <in.pdf> <out.pdf> <pages_csv> [--password <pw>]")
    }
    let inPath = parsed.positionals[0]
    let outPath = parsed.positionals[1]
    let pagesCSV = parsed.positionals[2]
    let password = parsed.options["--password"]

    let doc = loadPDF(inPath, password: password)
    let indices = parsePagesCSV(pagesCSV, maxPage: doc.pageCount)

    let outDoc = PDFDocument()
    var used = Set<Int>()
    for (pos, oneBased) in indices.enumerated() {
      let page: PDFPage
      if used.contains(oneBased) {
        let fresh = loadPDF(inPath, password: password)
        page = getPage(fresh, oneBased: oneBased)
      } else {
        used.insert(oneBased)
        page = getPage(doc, oneBased: oneBased)
      }
      outDoc.insert(page, at: pos)
    }

    atomicWrite(to: outPath) { tmpURL in
      if !outDoc.write(to: tmpURL) {
        throw NSError(domain: "PDFBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to write extracted PDF"])
      }
    }

    emitJSON(["ok": true, "pages": outDoc.pageCount])
  }

  // -------------------------------------------------------------------------
  // Subcommand 8: ocr
  // -------------------------------------------------------------------------

  static func renderPageToCGImage(_ page: PDFPage, dpi: CGFloat) -> CGImage? {
    let disp = displayedSize(of: page)
    let scale = dpi / 72.0
    let pxW = max(1, Int(ceil(disp.width * scale)))
    let pxH = max(1, Int(ceil(disp.height * scale)))
    let cs = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
    guard let ctx = CGContext(data: nil, width: pxW, height: pxH, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: bitmapInfo.rawValue) else {
      return nil
    }
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: pxW, height: pxH))
    ctx.scaleBy(x: scale, y: scale)
    page.displaysAnnotations = true
    page.draw(with: .cropBox, to: ctx)
    return ctx.makeImage()
  }

  static func recognizeText(in cgImage: CGImage) throws -> [VNRecognizedTextObservation] {
    var results: [VNRecognizedTextObservation] = []
    var reqError: Error?
    let request = VNRecognizeTextRequest { req, err in
      if let err = err {
        reqError = err
        return
      }
      results = (req.results as? [VNRecognizedTextObservation]) ?? []
    }
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    try handler.perform([request])
    if let err = reqError { throw err }
    return results
  }

  static func cmdOCR(_ rawArgs: [String]) {
    let parsed = parseArgs(rawArgs, valuedFlags: ["--password", "--pages"])
    guard parsed.positionals.count >= 2 else {
      fail("Usage: ocr <in.pdf> <out.pdf> [--pages 1,2] [--password <pw>]")
    }
    let doc = loadPDF(parsed.positionals[0], password: parsed.options["--password"])
    let outPath = parsed.positionals[1]

    let targetPages: Set<Int>
    if let csv = parsed.options["--pages"], !csv.isEmpty {
      targetPages = Set(parsePagesCSV(csv, maxPage: doc.pageCount))
    } else {
      targetPages = Set(1...max(1, doc.pageCount))
    }

    var pagesOCR: [Int] = []
    var wordsFound = 0

    atomicWrite(to: outPath) { tmpURL in
      guard let ctx = CGContext(tmpURL as CFURL, mediaBox: nil, nil) else {
        throw NSError(domain: "PDFBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not create CGPDFContext"])
      }
      for i in 0..<doc.pageCount {
        guard let page = doc.page(at: i) else { continue }
        let pageNum = i + 1
        let disp = displayedSize(of: page)
        var mediaBox = CGRect(origin: .zero, size: disp)

        ctx.beginPage(mediaBox: &mediaBox)
        ctx.saveGState()
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(mediaBox)
        page.displaysAnnotations = true
        page.draw(with: .cropBox, to: ctx)
        ctx.restoreGState()

        if targetPages.contains(pageNum), let cgImg = renderPageToCGImage(page, dpi: 250.0) {
          let observations = try recognizeText(in: cgImg)
          pagesOCR.append(pageNum)

          for obs in observations {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let text = candidate.string
            if text.isEmpty { continue }
            wordsFound += text.split(whereSeparator: \.isWhitespace).count

            let bb = obs.boundingBox
            let rx = bb.origin.x * disp.width
            let ry = bb.origin.y * disp.height
            let rw = bb.size.width * disp.width
            let rh = bb.size.height * disp.height
            guard rw > 0.5 && rh > 0.5 else { continue }

            let fontSize = max(4.0, rh * 0.85)
            let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
            let attrs: [NSAttributedString.Key: Any] = [.font: font]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let line = CTLineCreateWithAttributedString(attrStr)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            let scaleX = lineWidth > 0.1 ? (rw / lineWidth) : 1.0

            ctx.saveGState()
            ctx.setTextDrawingMode(.invisible)
            ctx.textMatrix = CGAffineTransform(a: scaleX, b: 0, c: 0, d: 1.0, tx: rx, ty: ry + descent)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
          }
        }
        ctx.endPage()
      }
      ctx.closePDF()
    }

    emitJSON([
      "pages_ocr": pagesOCR,
      "words_found": wordsFound
    ])
  }

  // -------------------------------------------------------------------------
  // Subcommand 9: compress
  // -------------------------------------------------------------------------

  static func encodeJPEG(_ cgImage: CGImage, quality: CGFloat) -> Data? {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
      return nil
    }
    let opts: [CFString: Any] = [
      kCGImageDestinationLossyCompressionQuality: max(0.05, min(1.0, quality))
    ]
    CGImageDestinationAddImage(dest, cgImage, opts as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return data as Data
  }

  static func vectorPageByteSize(_ page: PDFPage) -> Int {
    let disp = displayedSize(of: page)
    let data = NSMutableData()
    var mediaBox = CGRect(origin: .zero, size: disp)
    guard let consumer = CGDataConsumer(data: data as CFMutableData),
          let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
      return Int.max
    }
    ctx.beginPage(mediaBox: &mediaBox)
    page.displaysAnnotations = true
    page.draw(with: .cropBox, to: ctx)
    ctx.endPage()
    ctx.closePDF()
    return data.length
  }

  static func cmdCompress(_ rawArgs: [String]) {
    let parsed = parseArgs(rawArgs, valuedFlags: ["--password", "--dpi", "--quality"])
    guard parsed.positionals.count >= 2 else {
      fail("Usage: compress <in.pdf> <out.pdf> [--dpi 150] [--quality 0.72] [--password <pw>]")
    }
    let inPath = parsed.positionals[0]
    let outPath = parsed.positionals[1]
    let dpi = CGFloat(Double(parsed.options["--dpi"] ?? "150") ?? 150.0)
    let quality = CGFloat(Double(parsed.options["--quality"] ?? "0.72") ?? 0.72)

    let doc = loadPDF(inPath, password: parsed.options["--password"])
    let origAttrs = try? FileManager.default.attributesOfItem(atPath: inPath)
    let originalBytes = (origAttrs?[.size] as? NSNumber)?.intValue ?? 0

    atomicWrite(to: outPath) { tmpURL in
      guard let ctx = CGContext(tmpURL as CFURL, mediaBox: nil, nil) else {
        throw NSError(domain: "PDFBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not create CGPDFContext"])
      }
      for i in 0..<doc.pageCount {
        guard let page = doc.page(at: i) else { continue }
        let disp = displayedSize(of: page)
        var mediaBox = CGRect(origin: .zero, size: disp)
        let vecSize = vectorPageByteSize(page)

        var drewJPEG = false
        if let rendered = renderPageToCGImage(page, dpi: max(36.0, dpi)),
           let jpgData = encodeJPEG(rendered, quality: quality),
           jpgData.count + 1024 < vecSize,
           let provider = CGDataProvider(data: jpgData as CFData),
           let jpgImg = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) {
          ctx.beginPage(mediaBox: &mediaBox)
          ctx.draw(jpgImg, in: mediaBox)
          ctx.endPage()
          drewJPEG = true
        }

        if !drewJPEG {
          ctx.beginPage(mediaBox: &mediaBox)
          ctx.saveGState()
          ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
          ctx.fill(mediaBox)
          page.displaysAnnotations = true
          page.draw(with: .cropBox, to: ctx)
          ctx.restoreGState()
          ctx.endPage()
        }
      }
      ctx.closePDF()
    }

    let compAttrs = try? FileManager.default.attributesOfItem(atPath: outPath)
    let compressedBytes = (compAttrs?[.size] as? NSNumber)?.intValue ?? 0

    emitJSON([
      "original_bytes": originalBytes,
      "compressed_bytes": compressedBytes
    ])
  }

  // -------------------------------------------------------------------------
  // Subcommand 10: make-fixture & make-scanned-fixture
  // -------------------------------------------------------------------------

  static func drawText(_ text: String, at point: CGPoint, fontName: String = "Helvetica", size: CGFloat = 12, color: CGColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1), in ctx: CGContext) {
    let font = CTFontCreateWithName(fontName as CFString, size, nil)
    let attrs: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: NSColor(cgColor: color) ?? NSColor.black
    ]
    let attrStr = NSAttributedString(string: text, attributes: attrs)
    let line = CTLineCreateWithAttributedString(attrStr)
    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = point
    CTLineDraw(line, ctx)
    ctx.restoreGState()
  }

  static func cmdMakeFixture(_ rawArgs: [String]) {
    guard let outPath = rawArgs.first else {
      fail("Usage: make-fixture <out.pdf>")
    }

    // 1. Render base 2-page PDF content via CoreGraphics
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let consumer = CGDataConsumer(data: data as CFMutableData),
          let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
      fail("Could not create CGPDFContext for fixture")
    }

    // Page 1
    ctx.beginPage(mediaBox: &box)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(box)
    drawText("Ladder Application Form", at: CGPoint(x: 72, y: 730), fontName: "Helvetica-Bold", size: 20, in: ctx)
    drawText("Public Header", at: CGPoint(x: 72, y: 700), size: 12, in: ctx)
    drawText("CONFIDENTIAL SSN: 123-45-6789", at: CGPoint(x: 72, y: 676), size: 12, in: ctx)
    drawText("Invoice Total: $100.00", at: CGPoint(x: 72, y: 652), size: 12, in: ctx)

    drawText("Full Name:", at: CGPoint(x: 72, y: 586), size: 12, in: ctx)
    drawText("Notes:", at: CGPoint(x: 72, y: 544), size: 12, in: ctx)
    drawText("Agree:", at: CGPoint(x: 72, y: 454), size: 12, in: ctx)
    drawText("Tier:", at: CGPoint(x: 72, y: 414), size: 12, in: ctx)
    drawText("Basic", at: CGPoint(x: 174, y: 414), size: 11, in: ctx)
    drawText("Pro", at: CGPoint(x: 274, y: 414), size: 11, in: ctx)
    drawText("Country:", at: CGPoint(x: 72, y: 366), size: 12, in: ctx)
    drawText("Signature:", at: CGPoint(x: 72, y: 310), size: 12, in: ctx)
    ctx.endPage()

    // Page 2
    ctx.beginPage(mediaBox: &box)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(box)
    drawText("Page Two Terms and Conditions", at: CGPoint(x: 72, y: 720), fontName: "Helvetica-Bold", size: 16, in: ctx)
    drawText("This second page exists for testing multi-page PDF operations.", at: CGPoint(x: 72, y: 690), size: 12, in: ctx)
    ctx.endPage()

    let cgOutline: [String: Any] = [
      kCGPDFOutlineChildren as String: [
        [kCGPDFOutlineTitle as String: "Page 1", kCGPDFOutlineDestination as String: 1],
        [kCGPDFOutlineTitle as String: "Page 2", kCGPDFOutlineDestination as String: 2]
      ]
    ]
    CGPDFContextSetOutline(ctx, cgOutline as CFDictionary)
    ctx.closePDF()

    guard let doc = PDFDocument(data: data as Data),
          let page1 = doc.page(at: 0),
          doc.pageCount >= 2 else {
      fail("Could not load generated fixture PDF")
    }

    doc.documentAttributes = [
      PDFDocumentAttribute.titleAttribute: "Ladder Test Form",
      PDFDocumentAttribute.authorAttribute: "Ladder"
    ]

    let fieldBorder = PDFBorder()
    fieldBorder.lineWidth = 1.0

    // 1. full_name (:text, single-line)
    let fullName = PDFAnnotation(bounds: CGRect(x: 150, y: 580, width: 260, height: 24), forType: .widget, withProperties: nil)
    fullName.widgetFieldType = .text
    fullName.fieldName = "full_name"
    fullName.setValue("Full Name", forAnnotationKey: .widgetTextLabelUI)
    fullName.font = NSFont(name: "Helvetica", size: 12)
    fullName.backgroundColor = NSColor(srgbRed: 0.96, green: 0.97, blue: 1.0, alpha: 1.0)
    fullName.border = fieldBorder
    fullName.isMultiline = false
    page1.addAnnotation(fullName)

    // 2. notes (:text, multiline)
    let notes = PDFAnnotation(bounds: CGRect(x: 150, y: 490, width: 260, height: 72), forType: .widget, withProperties: nil)
    notes.widgetFieldType = .text
    notes.fieldName = "notes"
    notes.setValue("Notes", forAnnotationKey: .widgetTextLabelUI)
    notes.font = NSFont(name: "Helvetica", size: 11)
    notes.backgroundColor = NSColor(srgbRed: 0.96, green: 0.97, blue: 1.0, alpha: 1.0)
    notes.border = fieldBorder
    notes.isMultiline = true
    page1.addAnnotation(notes)

    // 3. agree (:checkbox, on_state "Yes")
    let agree = PDFAnnotation(bounds: CGRect(x: 150, y: 450, width: 18, height: 18), forType: .widget, withProperties: nil)
    agree.widgetFieldType = .button
    agree.widgetControlType = .checkBoxControl
    agree.fieldName = "agree"
    agree.setValue("Agree to Terms", forAnnotationKey: .widgetTextLabelUI)
    agree.buttonWidgetStateString = "Yes"
    agree.setValue(["Yes"], forAnnotationKey: .widgetOptions)
    agree.buttonWidgetState = .offState
    agree.border = fieldBorder
    page1.addAnnotation(agree)

    // 4. tier (:radio, 2 widgets: Basic, Pro)
    let tierBasic = PDFAnnotation(bounds: CGRect(x: 150, y: 410, width: 18, height: 18), forType: .widget, withProperties: nil)
    tierBasic.widgetFieldType = .button
    tierBasic.widgetControlType = .radioButtonControl
    tierBasic.fieldName = "tier"
    tierBasic.setValue("Basic Tier", forAnnotationKey: .widgetTextLabelUI)
    tierBasic.buttonWidgetStateString = "Basic"
    tierBasic.setValue(["Basic"], forAnnotationKey: .widgetOptions)
    tierBasic.buttonWidgetState = .offState
    tierBasic.border = fieldBorder
    page1.addAnnotation(tierBasic)

    let tierPro = PDFAnnotation(bounds: CGRect(x: 250, y: 410, width: 18, height: 18), forType: .widget, withProperties: nil)
    tierPro.widgetFieldType = .button
    tierPro.widgetControlType = .radioButtonControl
    tierPro.fieldName = "tier"
    tierPro.setValue("Pro Tier", forAnnotationKey: .widgetTextLabelUI)
    tierPro.buttonWidgetStateString = "Pro"
    tierPro.setValue(["Pro"], forAnnotationKey: .widgetOptions)
    tierPro.buttonWidgetState = .offState
    tierPro.border = fieldBorder
    page1.addAnnotation(tierPro)

    // 5. country (:choice, dropdown)
    let country = PDFAnnotation(bounds: CGRect(x: 150, y: 360, width: 180, height: 24), forType: .widget, withProperties: nil)
    country.widgetFieldType = .choice
    country.isListChoice = false
    country.fieldName = "country"
    country.setValue("Country", forAnnotationKey: .widgetTextLabelUI)
    country.choices = ["Australia", "Canada", "UK", "USA"]
    country.font = NSFont(name: "Helvetica", size: 12)
    country.backgroundColor = NSColor(srgbRed: 0.96, green: 0.97, blue: 1.0, alpha: 1.0)
    country.border = fieldBorder
    page1.addAnnotation(country)

    // 6. signature (:signature)
    let sig = PDFAnnotation(bounds: CGRect(x: 150, y: 290, width: 260, height: 50), forType: .widget, withProperties: nil)
    sig.widgetFieldType = .signature
    sig.fieldName = "signature"
    sig.setValue("Applicant Signature", forAnnotationKey: .widgetTextLabelUI)
    sig.border = fieldBorder
    page1.addAnnotation(sig)

    // Outline was already written into the base PDF via CGPDFContextSetOutline above.

    atomicWrite(to: outPath) { tmpURL in
      if !doc.write(to: tmpURL) {
        throw NSError(domain: "PDFBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to write fixture PDF"])
      }
    }

    emitJSON(["ok": true, "path": outPath])
  }

  static func cmdMakeScannedFixture(_ rawArgs: [String]) {
    guard let outPath = rawArgs.first else {
      fail("Usage: make-scanned-fixture <out.pdf>")
    }

    let pageW: CGFloat = 612
    let pageH: CGFloat = 792
    let scale: CGFloat = 200.0 / 72.0
    let pxW = Int(ceil(pageW * scale))
    let pxH = Int(ceil(pageH * scale))
    let cs = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

    guard let bmpCtx = CGContext(data: nil, width: pxW, height: pxH, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: bitmapInfo.rawValue) else {
      fail("Could not allocate bitmap context for scanned fixture")
    }
    bmpCtx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    bmpCtx.fill(CGRect(x: 0, y: 0, width: pxW, height: pxH))
    bmpCtx.scaleBy(x: scale, y: scale)
    drawText("SCANNED RECEIPT", at: CGPoint(x: 72, y: 620), fontName: "Helvetica-Bold", size: 36, in: bmpCtx)
    drawText("TOTAL 42.50", at: CGPoint(x: 72, y: 550), fontName: "Helvetica-Bold", size: 36, in: bmpCtx)

    guard let cgImg = bmpCtx.makeImage() else {
      fail("Could not create CGImage for scanned fixture")
    }

    atomicWrite(to: outPath) { tmpURL in
      var box = CGRect(x: 0, y: 0, width: pageW, height: pageH)
      guard let pdfCtx = CGContext(tmpURL as CFURL, mediaBox: &box, nil) else {
        throw NSError(domain: "PDFBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not create CGPDFContext"])
      }
      pdfCtx.beginPage(mediaBox: &box)
      pdfCtx.draw(cgImg, in: box)
      pdfCtx.endPage()
      pdfCtx.closePDF()
    }

    emitJSON(["ok": true, "path": outPath])
  }
}
