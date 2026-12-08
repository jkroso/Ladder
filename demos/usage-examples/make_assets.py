#!/usr/bin/env python3
"""Generate crisp, lightweight, zero-dependency assets for the six shipping
multi-app usage examples under `pages/usage examples/`.

Outputs:
  1. solar-quote/
     - roof-plan.pdf           (1:100 vector architectural roof plan)
     - site-photos/*.png       (3 crisp site inspection visuals)
  2. drone-gimbal/
     - gimbal-yoke.sc          (built via build_gimbal.jl using SolidCraft)
  3. wharf-inquiry/
     - foi-14b.pdf             (2-page FOI contract exhibit with redactions)
     - tenders.db              (SQLite DB: companies, bids, donations)
     - hearing/clips/*.png     (3 broadcast-style frames for project.cut)
     - hearing/audio/hansard.m4a
  4. creek-audit/
     - photos/*.png            (4 sampling-station visuals)
  5. product-launch/
     - customer-call.m4a       (voice memo clip)
     - funnel.db               (SQLite DB: campaigns, signups)
     - promo/clips/*.png       (3 product-launch frames for project.cut)
     - promo/audio/bed.m4a
     - poster/assets/hero.png  (dark editorial hero visual for project.art)
  6. harbour-festival/
     - site-plan.pdf           (1:200 vector waterfront venue layout)
     - poster/assets/harbour.png (twilight harbour lantern visual for project.art)
"""

import math
import os
import sqlite3
import struct
import subprocess
import tempfile

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.normpath(os.path.join(SCRIPT_DIR, "..", ".."))
EXAMPLES_ROOT = os.path.join(REPO_ROOT, "pages", "usage examples")


# ---------------------------------------------------------------------------
# Minimal PDF 1.4 writer (multi-page capable, Helvetica + Helvetica-Bold)
# ---------------------------------------------------------------------------

def pdf_escape(text: str) -> str:
    text = text.replace("\u00b7", "|").replace("\u2014", "-").replace("\u2013", "-")
    return text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")


def write_pdf(out_path: str, pages: list[tuple[float, float, list[str]]]) -> None:
    """Write a clean PDF 1.4 with one or more (width, height, ops) pages."""
    objs: list[bytes] = []
    # 1: Catalog, 2: Pages, 3: Helvetica, 4: Helvetica-Bold
    page_obj_ids = []
    next_id = 5
    page_entries = []
    for w, h, ops in pages:
        p_id = next_id
        c_id = next_id + 1
        next_id += 2
        page_obj_ids.append(p_id)
        page_entries.append((p_id, c_id, w, h, "\n".join(ops).encode("ascii")))

    kids = " ".join(f"{pid} 0 R" for pid in page_obj_ids)
    objs.append(b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
    objs.append(f"2 0 obj\n<< /Type /Pages /Kids [{kids}] /Count {len(pages)} >>\nendobj\n".encode("ascii"))
    objs.append(b"3 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n")
    objs.append(b"4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>\nendobj\n")

    for p_id, c_id, w, h, stream in page_entries:
        objs.append(
            (
                f"{p_id} 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {w:.2f} {h:.2f}] "
                f"/Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents {c_id} 0 R >>\nendobj\n"
            ).encode("ascii")
        )
        objs.append(
            f"{c_id} 0 obj\n<< /Length {len(stream)} >>\nstream\n".encode("ascii")
            + stream
            + b"\nendstream\nendobj\n"
        )

    buf = bytearray(b"%PDF-1.4\n")
    offsets = [0]
    for o in objs:
        offsets.append(len(buf))
        buf.extend(o)
    xref = len(buf)
    buf.extend(f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode("ascii"))
    for off in offsets[1:]:
        buf.extend(f"{off:010d} 00000 n \n".encode("ascii"))
    buf.extend(
        f"trailer\n<< /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode("ascii")
    )

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "wb") as f:
        f.write(buf)
    print(f"Wrote {os.path.relpath(out_path, REPO_ROOT)} ({len(buf):,} B)")


class Canvas:
    """Top-left coordinate helper emitting PDF drawing commands."""

    def __init__(self, w: float, h: float):
        self.w = w
        self.h = h
        self.ops: list[str] = []

    def py(self, y: float) -> float:
        return self.h - y

    def rect(self, x: float, y: float, w: float, h: float, fill=None, stroke=None, lw: float = 1.0, dash=None):
        self.ops.append("q")
        if dash:
            self.ops.append(f"[{dash}] 0 d")
        if fill is not None:
            self.ops.append(f"{fill[0]:.3f} {fill[1]:.3f} {fill[2]:.3f} rg")
        if stroke is not None:
            self.ops.append(f"{stroke[0]:.3f} {stroke[1]:.3f} {stroke[2]:.3f} RG {lw:.2f} w")
        op = "B" if (fill is not None and stroke is not None) else ("f" if fill is not None else "S")
        self.ops.append(f"{x:.2f} {self.py(y + h):.2f} {w:.2f} {h:.2f} re {op}")
        self.ops.append("Q")

    def line(self, x1: float, y1: float, x2: float, y2: float, stroke=(0.2, 0.2, 0.2), lw: float = 1.0, dash=None):
        self.ops.append("q")
        if dash:
            self.ops.append(f"[{dash}] 0 d")
        self.ops.append(f"{stroke[0]:.3f} {stroke[1]:.3f} {stroke[2]:.3f} RG {lw:.2f} w")
        self.ops.append(f"{x1:.2f} {self.py(y1):.2f} m {x2:.2f} {self.py(y2):.2f} l S")
        self.ops.append("Q")

    def poly(self, pts: list[tuple[float, float]], fill=None, stroke=None, lw: float = 1.0, closed: bool = True):
        if not pts:
            return
        self.ops.append("q")
        if fill is not None:
            self.ops.append(f"{fill[0]:.3f} {fill[1]:.3f} {fill[2]:.3f} rg")
        if stroke is not None:
            self.ops.append(f"{stroke[0]:.3f} {stroke[1]:.3f} {stroke[2]:.3f} RG {lw:.2f} w")
        seg = [f"{pts[0][0]:.2f} {self.py(pts[0][1]):.2f} m"]
        for x, y in pts[1:]:
            seg.append(f"{x:.2f} {self.py(y):.2f} l")
        if closed:
            seg.append("h")
        op = "B" if (fill is not None and stroke is not None) else ("f" if fill is not None else "S")
        seg.append(op)
        self.ops.append(" ".join(seg))
        self.ops.append("Q")

    def circle(self, cx: float, cy: float, r: float, fill=None, stroke=None, lw: float = 1.0):
        k = r * 0.55228475
        y = self.py(cy)
        self.ops.append("q")
        if fill is not None:
            self.ops.append(f"{fill[0]:.3f} {fill[1]:.3f} {fill[2]:.3f} rg")
        if stroke is not None:
            self.ops.append(f"{stroke[0]:.3f} {stroke[1]:.3f} {stroke[2]:.3f} RG {lw:.2f} w")
        op = "B" if (fill is not None and stroke is not None) else ("f" if fill is not None else "S")
        self.ops.append(
            f"{cx + r:.2f} {y:.2f} m "
            f"{cx + r:.2f} {y + k:.2f} {cx + k:.2f} {y + r:.2f} {cx:.2f} {y + r:.2f} c "
            f"{cx - k:.2f} {y + r:.2f} {cx - r:.2f} {y + k:.2f} {cx - r:.2f} {y:.2f} c "
            f"{cx - r:.2f} {y - k:.2f} {cx - k:.2f} {y - r:.2f} {cx:.2f} {y - r:.2f} c "
            f"{cx + k:.2f} {y - r:.2f} {cx + r:.2f} {y - k:.2f} {cx + r:.2f} {y:.2f} c {op}"
        )
        self.ops.append("Q")

    def text(self, s: str, x: float, y: float, size: float = 10.0, color=(0.15, 0.15, 0.15), bold: bool = False):
        font = "/F2" if bold else "/F1"
        self.ops.append(
            f"BT {font} {size:.1f} Tf {color[0]:.3f} {color[1]:.3f} {color[2]:.3f} rg "
            f"{x:.2f} {self.py(y):.2f} Td ({pdf_escape(s)}) Tj ET"
        )


def render_canvas_png(canvas: Canvas, out_png: str, max_dim: int = 960) -> None:
    """Render a vector Canvas to a crisp antialiased PNG via CoreGraphics (`sips`)."""
    os.makedirs(os.path.dirname(out_png), exist_ok=True)
    with tempfile.NamedTemporaryFile(suffix=".pdf", delete=False) as tf:
        tmp_pdf = tf.name
    try:
        write_pdf_silent(tmp_pdf, [(canvas.w, canvas.h, canvas.ops)])
        subprocess.run(
            ["sips", "-s", "format", "png", "-Z", str(max_dim), tmp_pdf, "--out", out_png],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    finally:
        if os.path.exists(tmp_pdf):
            os.remove(tmp_pdf)
    sz = os.path.getsize(out_png)
    print(f"Wrote {os.path.relpath(out_png, REPO_ROOT)} ({sz:,} B)")


def write_pdf_silent(out_path: str, pages: list[tuple[float, float, list[str]]]) -> None:
    objs: list[bytes] = []
    page_obj_ids = []
    next_id = 5
    page_entries = []
    for w, h, ops in pages:
        p_id, c_id = next_id, next_id + 1
        next_id += 2
        page_obj_ids.append(p_id)
        page_entries.append((p_id, c_id, w, h, "\n".join(ops).encode("ascii")))
    kids = " ".join(f"{pid} 0 R" for pid in page_obj_ids)
    objs.append(b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
    objs.append(f"2 0 obj\n<< /Type /Pages /Kids [{kids}] /Count {len(pages)} >>\nendobj\n".encode("ascii"))
    objs.append(b"3 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n")
    objs.append(b"4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>\nendobj\n")
    for p_id, c_id, w, h, stream in page_entries:
        objs.append(
            (
                f"{p_id} 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {w:.2f} {h:.2f}] "
                f"/Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents {c_id} 0 R >>\nendobj\n"
            ).encode("ascii")
        )
        objs.append(
            f"{c_id} 0 obj\n<< /Length {len(stream)} >>\nstream\n".encode("ascii")
            + stream
            + b"\nendstream\nendobj\n"
        )
    buf = bytearray(b"%PDF-1.4\n")
    offsets = [0]
    for o in objs:
        offsets.append(len(buf))
        buf.extend(o)
    xref = len(buf)
    buf.extend(f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode("ascii"))
    for off in offsets[1:]:
        buf.extend(f"{off:010d} 00000 n \n".encode("ascii"))
    buf.extend(f"trailer\n<< /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode("ascii"))
    with open(out_path, "wb") as f:
        f.write(buf)


def hex_rgb(h: str) -> tuple[float, float, float]:
    h = h.lstrip("#")
    return (int(h[0:2], 16) / 255.0, int(h[2:4], 16) / 255.0, int(h[4:6], 16) / 255.0)


# ---------------------------------------------------------------------------
# 1. Solar Quote: roof-plan.pdf + 3 site-photos
# ---------------------------------------------------------------------------

def build_solar_assets() -> None:
    base = os.path.join(EXAMPLES_ROOT, "solar-quote")
    W, H = 520.0, 340.0
    PT_PER_M = 72.0 / 2.54  # 28.3464567 pt/m @ 1:100
    rw, rh = 11.80 * PT_PER_M, 7.20 * PT_PER_M
    x0, y0 = 92.0, 56.0
    x1, y1 = x0 + rw, y0 + rh
    ymid = y0 + rh / 2.0

    c = Canvas(W, H)
    c.rect(0, 0, W, H, fill=(1.0, 1.0, 1.0))
    c.rect(16, 16, W - 32, H - 32, stroke=(0.76, 0.73, 0.68), lw=0.75)
    c.line(16, H - 44, W - 16, H - 44, stroke=(0.76, 0.73, 0.68), lw=0.5)

    # Eaves dashed overhang
    e = 9.0
    c.rect(x0 - e, y0 - e, rw + 2 * e, rh + 2 * e, stroke=(0.45, 0.41, 0.36), lw=0.7, dash="3 2")

    # Hip lines
    hip = 42.0
    c.poly([(x0, y0), (x0 + hip, ymid), (x0, y1)], stroke=(0.68, 0.64, 0.58), lw=0.6, closed=False)
    c.poly([(x1, y0), (x1 - hip, ymid), (x1, y1)], stroke=(0.68, 0.64, 0.58), lw=0.6, closed=False)

    # Main roof outline
    c.rect(x0, y0, rw, rh, stroke=(0.20, 0.17, 0.14), lw=2.2)
    c.line(x0 + hip, ymid, x1 - hip, ymid, stroke=(0.20, 0.17, 0.14), lw=1.8)
    c.line(x0, ymid, x0 + hip, ymid, stroke=(0.55, 0.50, 0.44), lw=0.6, dash="2 2")
    c.line(x1 - hip, ymid, x1, ymid, stroke=(0.55, 0.50, 0.44), lw=0.6, dash="2 2")

    # Skylight on north pitch: 2.2m x 1.3m
    sk_x0, sk_y0 = x0 + 3.2 * PT_PER_M, y0 + 0.55 * PT_PER_M
    sk_w, sk_h = 2.2 * PT_PER_M, 1.3 * PT_PER_M
    c.rect(sk_x0, sk_y0, sk_w, sk_h, fill=(0.96, 0.95, 0.92), stroke=(0.20, 0.17, 0.14), lw=1.2)
    c.line(sk_x0, sk_y0, sk_x0 + sk_w, sk_y0 + sk_h, stroke=(0.55, 0.51, 0.45), lw=0.6)
    c.line(sk_x0 + sk_w, sk_y0, sk_x0, sk_y0 + sk_h, stroke=(0.55, 0.51, 0.45), lw=0.6)

    # Inverter / MSB box on east wall
    c.rect(x1, ymid + 54, 18, 22, fill=(0.93, 0.94, 0.96), stroke=(0.25, 0.30, 0.38), lw=1.0)
    c.text("MSB", x1 + 2.5, ymid + 68, size=6.5, color=(0.20, 0.25, 0.33), bold=True)

    # Plumbing vent on south pitch
    vx, vy, vr = x0 + 2.4 * PT_PER_M, ymid + 1.8 * PT_PER_M, 5.5
    c.circle(vx, vy, vr, stroke=(0.25, 0.22, 0.18), lw=0.9)
    c.line(vx - vr, vy, vx + vr, vy, stroke=(0.25, 0.22, 0.18), lw=0.7)
    c.line(vx, vy - vr, vx, vy + vr, stroke=(0.25, 0.22, 0.18), lw=0.7)

    # North arrow
    nx, ny = 46.0, 56.0
    c.line(nx, ny + 22, nx, ny, stroke=(0.25, 0.22, 0.18), lw=1.1)
    c.poly([(nx - 4.5, ny + 7), (nx, ny), (nx + 4.5, ny + 7)], stroke=(0.25, 0.22, 0.18), lw=1.1, closed=False)
    c.text("N", nx - 3.2, ny - 5, size=9.0, color=(0.20, 0.18, 0.16), bold=True)

    # Bottom width dimension
    c.line(x0, y1 + 22, x1, y1 + 22, stroke=(0.48, 0.44, 0.39), lw=0.6)
    c.line(x0, y1 + 17, x0, y1 + 27, stroke=(0.48, 0.44, 0.39), lw=0.6)
    c.line(x1, y1 + 17, x1, y1 + 27, stroke=(0.48, 0.44, 0.39), lw=0.6)

    c.text("NORTH PITCH  22 deg  (AZIMUTH 4 deg)", x0 + rw / 2 - 74, y0 - 11, size=7.5, color=(0.38, 0.35, 0.30))
    c.text("SOUTH PITCH  22 deg", x0 + rw / 2 - 40, ymid + 54, size=8.0, color=(0.46, 0.42, 0.37))
    c.text("SKYLIGHT", sk_x0 + 11, sk_y0 + sk_h / 2 + 2.5, size=7.0, color=(0.28, 0.26, 0.22))
    c.text("11.80 m", x0 + rw / 2 - 16, y1 + 33, size=8.0, color=(0.32, 0.29, 0.25))
    c.text("48 BANKSIA RD, NEWCASTLE  |  ROOF PLAN A-104  |  SCALE 1:100 @ A3", 28, H - 27, size=7.5, color=(0.30, 0.28, 0.25))
    c.text("SOLAR SURVEY REV B", W - 116, H - 27, size=7.5, color=(0.42, 0.38, 0.34), bold=True)

    write_pdf(os.path.join(base, "roof-plan.pdf"), [(W, H, c.ops)])

    # Site inspection photos (3 crisp architectural/field visuals)
    photos_dir = os.path.join(base, "site-photos")

    # 1. roof-north.png
    p = Canvas(640, 420)
    p.rect(0, 0, 640, 230, fill=hex_rgb("#8ec5e8"))
    p.rect(0, 140, 640, 90, fill=hex_rgb("#b8dcf2"))
    p.circle(540, 68, 28, fill=hex_rgb("#fde68a"))
    # House roof slope in perspective
    p.poly([(40, 310), (140, 165), (530, 165), (610, 310)], fill=hex_rgb("#475569"), stroke=hex_rgb("#1e293b"), lw=2.0)
    # Corrugated ribs
    for x in range(155, 525, 22):
        p.line(x, 168, x - 45 + (x - 155) * 0.22, 308, stroke=hex_rgb("#64748b"), lw=1.0)
    # Skylight
    p.poly([(248, 200), (318, 200), (312, 245), (238, 245)], fill=hex_rgb("#cbd5e1"), stroke=hex_rgb("#0f172a"), lw=2.0)
    # Wall & eaves
    p.rect(55, 310, 540, 110, fill=hex_rgb("#e7e2d8"))
    p.rect(40, 304, 570, 12, fill=hex_rgb("#cbd5e1"), stroke=hex_rgb("#334155"), lw=1.0)
    p.rect(120, 340, 96, 62, fill=hex_rgb("#38bdf8"), stroke=hex_rgb("#334155"), lw=2.0)
    p.rect(420, 340, 96, 62, fill=hex_rgb("#38bdf8"), stroke=hex_rgb("#334155"), lw=2.0)
    # Photo caption bar (centered for square gallery thumbnails & full view)
    p.rect(176, 18, 288, 30, fill=hex_rgb("#0f172a"))
    p.text("NORTH ROOF PITCH · COLORBOND 22 DEG", 192, 37, size=10.5, color=(0.95, 0.96, 0.98), bold=True)
    render_canvas_png(p, os.path.join(photos_dir, "roof-north.png"), max_dim=720)

    # 2. switchboard.png
    p = Canvas(640, 420)
    p.rect(0, 0, 640, 420, fill=hex_rgb("#d6cfc2"))
    p.rect(110, 48, 420, 330, fill=hex_rgb("#e2e8f0"), stroke=hex_rgb("#334155"), lw=3.0)
    p.rect(134, 72, 372, 282, fill=hex_rgb("#cbd5e1"), stroke=hex_rgb("#64748b"), lw=1.5)
    # DIN rail + breakers
    p.rect(155, 118, 330, 88, fill=hex_rgb("#f8fafc"), stroke=hex_rgb("#475569"), lw=1.5)
    labels = ["MAIN 63A", "RCD 1", "RCD 2", "OVEN", "A/C", "SOLAR", "SPARE", "SPARE"]
    for i, lab in enumerate(labels):
        bx = 166 + i * 39
        col = hex_rgb("#ef4444") if i == 0 else (hex_rgb("#22c55e") if i == 5 else (hex_rgb("#94a3b8") if i >= 6 else hex_rgb("#334155")))
        p.rect(bx, 130, 31, 64, fill=hex_rgb("#e2e8f0"), stroke=hex_rgb("#475569"), lw=1.0)
        p.rect(bx + 6, 154, 19, 14, fill=col)
        p.text(lab[:5], bx + 2, 125, size=6.5, color=(0.15, 0.18, 0.22), bold=True)
    # Smart meter
    p.rect(170, 232, 150, 96, fill=hex_rgb("#1e293b"), stroke=hex_rgb("#0f172a"), lw=2.0)
    p.rect(188, 250, 114, 34, fill=hex_rgb("#86efac"))
    p.text("014289 kWh", 200, 272, size=13.0, color=hex_rgb("#14532d"), bold=True)
    p.text("BI-DIRECTIONAL OK", 188, 308, size=8.5, color=(0.82, 0.88, 0.94))
    # Clear space note
    p.rect(344, 232, 140, 96, fill=hex_rgb("#fef3c7"), stroke=hex_rgb("#d97706"), lw=1.5, dash="4 3")
    p.text("2 SPARE POLES", 362, 274, size=10.5, color=hex_rgb("#92400e"), bold=True)
    p.text("READY FOR 10kW", 362, 294, size=9.5, color=hex_rgb("#92400e"))
    p.rect(180, 14, 280, 28, fill=hex_rgb("#0f172a"))
    p.text("MAIN SWITCHBOARD · 63A SINGLE-PHASE", 196, 32, size=10.0, color=(0.95, 0.96, 0.98), bold=True)
    render_canvas_png(p, os.path.join(photos_dir, "switchboard.png"), max_dim=720)

    # 3. meter-box.png
    p = Canvas(640, 420)
    p.rect(0, 0, 640, 420, fill=hex_rgb("#c8b6a6"))
    # Brick courses
    for row in range(0, 420, 28):
        p.line(0, row, 640, row, stroke=hex_rgb("#b09b88"), lw=1.2)
    # Garage east wall battery clearance zone
    p.rect(180, 92, 240, 270, fill=hex_rgb("#dcfce7"), stroke=hex_rgb("#16a34a"), lw=2.5, dash="6 4")
    p.text("BATTERY WALL ZONE", 224, 198, size=13.0, color=hex_rgb("#166534"), bold=True)
    p.text("1.2 m clear · shaded east wall", 215, 222, size=10.5, color=hex_rgb("#15803d"))
    p.text("1.8 m to MSB conduit entry", 222, 242, size=10.0, color=hex_rgb("#15803d"))
    p.rect(470, 120, 96, 128, fill=hex_rgb("#475569"), stroke=hex_rgb("#1e293b"), lw=2.0)
    p.text("MSB", 502, 188, size=12.0, color=(0.95, 0.96, 0.98), bold=True)
    p.line(420, 180, 470, 180, stroke=hex_rgb("#ea580c"), lw=4.0)
    p.rect(176, 18, 288, 30, fill=hex_rgb("#0f172a"))
    p.text("EAST WALL · INVERTER & BATTERY BAY", 196, 37, size=10.5, color=(0.95, 0.96, 0.98), bold=True)
    render_canvas_png(p, os.path.join(photos_dir, "meter-box.png"), max_dim=720)


# ---------------------------------------------------------------------------
# 2. Drone Gimbal: watertight binary STL (2-axis CNC gimbal yoke)
# ---------------------------------------------------------------------------

def add_box_tris(tris: list, cx: float, cy: float, cz: float, sx: float, sy: float, sz: float):
    hx, hy, hz = sx / 2.0, sy / 2.0, sz / 2.0
    v = [
        (cx - hx, cy - hy, cz - hz),
        (cx + hx, cy - hy, cz - hz),
        (cx + hx, cy + hy, cz - hz),
        (cx - hx, cy + hy, cz - hz),
        (cx - hx, cy - hy, cz + hz),
        (cx + hx, cy - hy, cz + hz),
        (cx + hx, cy + hy, cz + hz),
        (cx - hx, cy + hy, cz + hz),
    ]
    faces = [
        (0, 2, 1), (0, 3, 2),  # bottom
        (4, 5, 6), (4, 6, 7),  # top
        (0, 1, 5), (0, 5, 4),  # front
        (2, 3, 7), (2, 7, 6),  # back
        (0, 4, 7), (0, 7, 3),  # left
        (1, 2, 6), (1, 6, 5),  # right
    ]
    for a, b, c in faces:
        tris.append((v[a], v[b], v[c]))


def add_cylinder_tris(tris: list, cx: float, cy: float, cz: float, r: float, h: float, axis: str = "z", segs: int = 28):
    hh = h / 2.0

    def pt(angle: float, along: float):
        ca, sa = r * math.cos(angle), r * math.sin(angle)
        if axis == "z":
            return (cx + ca, cy + sa, cz + along)
        elif axis == "x":
            return (cx + along, cy + ca, cz + sa)
        else:
            return (cx + ca, cy + along, cz + sa)

    c_bot = pt(0, -hh)
    c_top = pt(0, hh)
    # Override center points properly
    if axis == "z":
        c_bot, c_top = (cx, cy, cz - hh), (cx, cy, cz + hh)
    elif axis == "x":
        c_bot, c_top = (cx - hh, cy, cz), (cx + hh, cy, cz)
    else:
        c_bot, c_top = (cx, cy - hh, cz), (cx, cy + hh, cz)

    for i in range(segs):
        a0 = 2.0 * math.pi * i / segs
        a1 = 2.0 * math.pi * (i + 1) / segs
        b0, b1 = pt(a0, -hh), pt(a1, -hh)
        t0, t1 = pt(a0, hh), pt(a1, hh)
        tris.append((b0, b1, t1))
        tris.append((b0, t1, t0))
        tris.append((c_top, t0, t1))
        tris.append((c_bot, b1, b0))


def write_binary_stl(out_path: str, tris: list) -> None:
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    header = b"Ladder Mk4 2-Axis Carbon/Al Gimbal Yoke (mm)" + b" " * 36
    header = header[:80]
    buf = bytearray(header)
    buf.extend(struct.pack("<I", len(tris)))
    for p0, p1, p2 in tris:
        ux, uy, uz = p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2]
        vx, vy, vz = p2[0] - p0[0], p2[1] - p0[1], p2[2] - p0[2]
        nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
        mag = math.sqrt(nx * nx + ny * ny + nz * nz) or 1.0
        buf.extend(
            struct.pack(
                "<12fH",
                nx / mag, ny / mag, nz / mag,
                p0[0], p0[1], p0[2],
                p1[0], p1[1], p1[2],
                p2[0], p2[1], p2[2],
                0,
            )
        )
    with open(out_path, "wb") as f:
        f.write(buf)
    print(f"Wrote {os.path.relpath(out_path, REPO_ROOT)} ({len(buf):,} B, {len(tris)} tris)")


def build_gimbal_assets() -> None:
    base = os.path.join(EXAMPLES_ROOT, "drone-gimbal")
    tris: list = []

    # Top vibration-damper mounting plate (mm)
    add_box_tris(tris, 0, 0, 52, 66, 52, 5)
    for dx in (-26, 26):
        for dy in (-19, 19):
            add_cylinder_tris(tris, dx, dy, 57, 4.5, 6, axis="z", segs=18)

    # Yaw brushless motor housing + central shaft
    add_cylinder_tris(tris, 0, 0, 40, 17, 18, axis="z", segs=32)
    add_cylinder_tris(tris, 0, 0, 29, 10, 6, axis="z", segs=24)

    # Main horizontal yoke crossbar (stiffened I-beam profile)
    add_box_tris(tris, 0, 0, 24, 118, 20, 7)
    add_box_tris(tris, 0, 0, 19, 110, 9, 5)  # underside central rib

    # Left & right vertical fork arms with tapered gussets
    for side in (-1, 1):
        add_box_tris(tris, side * 55, 0, -10, 8, 22, 64)
        add_box_tris(tris, side * 48, 0, 16, 12, 14, 10)  # corner gusset
        # Pitch motor housings at lower arm ends (along X axis)
        add_cylinder_tris(tris, side * 62, 0, -34, 15, 11, axis="x", segs=28)
        add_cylinder_tris(tris, side * 49, 0, -34, 7, 10, axis="x", segs=20)

    # Suspended camera cradle tray + lens ring
    add_box_tris(tris, 0, 0, -54, 86, 46, 5)
    for side in (-1, 1):
        add_box_tris(tris, side * 41, 0, -43, 5, 22, 22)
    # Camera body + optical barrel mockup inside cradle
    add_box_tris(tris, 0, -2, -33, 56, 36, 34)
    add_cylinder_tris(tris, 0, 24, -33, 14, 22, axis="y", segs=28)
    add_cylinder_tris(tris, 0, 36, -33, 15.5, 4, axis="y", segs=28)

    write_binary_stl(os.path.join(base, "gimbal-yoke.stl"), tris)


# ---------------------------------------------------------------------------
# 3. Wharf Inquiry: foi-14b.pdf + tenders.db + hearing/ media
# ---------------------------------------------------------------------------

def build_wharf_assets() -> None:
    base = os.path.join(EXAMPLES_ROOT, "wharf-inquiry")

    # 2-page FOI PDF exhibit
    W, H = 595.0, 842.0  # A4
    p1 = Canvas(W, H)
    p1.rect(0, 0, W, H, fill=(1.0, 1.0, 1.0))
    p1.rect(44, 44, W - 88, 62, fill=hex_rgb("#f4f1ea"), stroke=hex_rgb("#cbd5e1"), lw=0.8)
    p1.text("DEPARTMENT OF MARITIME INFRASTRUCTURE", 60, 68, size=11.0, color=hex_rgb("#0f172a"), bold=True)
    p1.text("FREEDOM OF INFORMATION RELEASE  |  FILE REF: FOI-2026-14B  |  PAGE 1 OF 2", 60, 88, size=8.5, color=hex_rgb("#475569"))

    # Red stamp (cleanly right of shortened title, zero overlap with title or metadata)
    p1.rect(412, 122, 138, 36, fill=(1.0, 0.96, 0.95), stroke=hex_rgb("#b91c1c"), lw=1.6)
    p1.text("SIGNED 14 OCT 2026", 424, 138, size=9.5, color=hex_rgb("#b91c1c"), bold=True)
    p1.text("3 DAYS PRIOR TO BOARD", 424, 151, size=7.2, color=hex_rgb("#991b1b"))

    p1.text("CONTRACT VARIATION #07 — WHARF 4 BERTH", 48, 144, size=11.5, color=hex_rgb("#0f172a"), bold=True)
    p1.line(48, 168, W - 48, 168, stroke=hex_rgb("#cbd5e1"), lw=0.8)

    meta = [
        ("Contract No:", "MI-2026-W4-019 (Original Scope: $84,500,000)"),
        ("Awarded Vendor:", "Harbourline Maritime Group Pty Ltd (ABN 48 910 223 411)"),
        ("Variation Amount:", "+$57,500,000  (Revised Total: $142,000,000 AUD)"),
        ("Procurement Route:", "Direct Sole-Source Variation — Competitive Tender Waived"),
    ]
    y = 196
    for k, v in meta:
        p1.text(k, 48, y, size=9.5, color=hex_rgb("#475569"), bold=True)
        p1.text(v, 168, y, size=9.5, color=hex_rgb("#0f172a"))
        y += 22

    # Highlighted Clause 14.3
    p1.rect(44, 296, W - 88, 128, fill=hex_rgb("#fef9c3"), stroke=hex_rgb("#eab308"), lw=1.2)
    p1.text("CLAUSE 14.3 — SOLE-SOURCE URGENCY WAIVER (FLAGGED EXHIBIT)", 58, 318, size=10.0, color=hex_rgb("#854d0e"), bold=True)
    lines = [
        "Pursuant to Ministerial Direction 2026/09, the Procurement Committee waives",
        "open-market re-tendering for the Berth 4 crane rail and dredging extension.",
        "No competing commercial proposals from Pacific Dredge or Tasman Port Works",
        "were tabled prior to execution on 14 October 2026. Formal Board ratification",
        "was recorded retroactively at the 17 October 2026 meeting (Minute 4.2).",
    ]
    ly = 340
    for ln in lines:
        p1.text(ln, 58, ly, size=9.5, color=hex_rgb("#1e293b"))
        ly += 16

    # Redacted paragraph block
    p1.text("CLAUSE 14.4 — ADVISORY CONSULTATION NOTES", 48, 462, size=10.0, color=hex_rgb("#0f172a"), bold=True)
    p1.text("Treasury risk assessment received 11 October 2026 raised concerns regarding", 48, 484, size=9.5, color=hex_rgb("#1e293b"))
    p1.rect(48, 496, 390, 14, fill=(0.08, 0.08, 0.09))
    p1.text("[REDACTED s.47C]", 446, 507, size=7.5, color=hex_rgb("#b91c1c"), bold=True)
    p1.rect(48, 516, 310, 14, fill=(0.08, 0.08, 0.09))
    p1.text("and recommended delaying execution until independent cost verification.", 48, 548, size=9.5, color=hex_rgb("#1e293b"))

    # Signature lines
    p1.line(48, 690, 260, 690, stroke=hex_rgb("#334155"), lw=0.9)
    p1.text("Approved: Office of the Deputy Director", 48, 706, size=8.5, color=hex_rgb("#475569"))
    p1.line(330, 690, 542, 690, stroke=hex_rgb("#334155"), lw=0.9)
    p1.text("Executed: 14 October 2026 (16:40 AEST)", 330, 706, size=8.5, color=hex_rgb("#475569"))

    p2 = Canvas(W, H)
    p2.rect(0, 0, W, H, fill=(1.0, 1.0, 1.0))
    p2.rect(44, 44, W - 88, 52, fill=hex_rgb("#f4f1ea"), stroke=hex_rgb("#cbd5e1"), lw=0.8)
    p2.text("FOI-2026-14B  |  SCHEDULE B: COST VARIATION BREAKDOWN  |  PAGE 2 OF 2", 60, 75, size=9.5, color=hex_rgb("#0f172a"), bold=True)
    rows = [
        ("Item", "Original Bid", "Variation #07", "Revised Total"),
        ("Marine piling & quay wall", "$38,200,000", "+$19,800,000", "$58,000,000"),
        ("Deep-water dredging", "$24,100,000", "+$16,400,000", "$40,500,000"),
        ("Gantry rail & substation", "$14,800,000", "+$12,300,000", "$27,100,000"),
        ("Project management & contingency", "$7,400,000", "+$9,000,000", "$16,400,000"),
        ("TOTAL CONTRACT VALUE", "$84,500,000", "+$57,500,000", "$142,000,000"),
    ]
    ry = 136
    for idx, r in enumerate(rows):
        bg = hex_rgb("#e2e8f0") if idx in (0, 5) else (hex_rgb("#f8fafc") if idx % 2 == 0 else (1.0, 1.0, 1.0))
        p2.rect(48, ry - 14, W - 96, 26, fill=bg, stroke=hex_rgb("#cbd5e1"), lw=0.6)
        bold = idx in (0, 5)
        p2.text(r[0], 58, ry + 2, size=9.0, color=hex_rgb("#0f172a"), bold=bold)
        p2.text(r[1], 282, ry + 2, size=9.0, color=hex_rgb("#0f172a"), bold=bold)
        p2.text(r[2], 376, ry + 2, size=9.0, color=hex_rgb("#991b1b") if idx > 0 else hex_rgb("#0f172a"), bold=bold)
        p2.text(r[3], 468, ry + 2, size=9.0, color=hex_rgb("#0f172a"), bold=bold)
        ry += 28

    write_pdf(os.path.join(base, "foi-14b.pdf"), [(W, H, p1.ops), (W, H, p2.ops)])

    # SQLite database: tenders.db
    db_path = os.path.join(base, "tenders.db")
    if os.path.exists(db_path):
        os.remove(db_path)
    conn = sqlite3.connect(db_path)
    cur = conn.cursor()
    cur.execute("PRAGMA foreign_keys = ON")
    cur.executescript(
        """
        CREATE TABLE companies (
            id INTEGER PRIMARY KEY,
            name TEXT NOT NULL,
            city TEXT NOT NULL,
            directors INTEGER NOT NULL
        );
        CREATE TABLE bids (
            id INTEGER PRIMARY KEY,
            company_id INTEGER NOT NULL REFERENCES companies(id),
            tender_ref TEXT NOT NULL,
            original_aud_m REAL NOT NULL,
            variation_aud_m REAL NOT NULL,
            awarded TEXT NOT NULL,
            signed_date TEXT NOT NULL
        );
        CREATE TABLE donations (
            id INTEGER PRIMARY KEY,
            company_id INTEGER NOT NULL REFERENCES companies(id),
            financial_year TEXT NOT NULL,
            amount_aud INTEGER NOT NULL,
            recipient TEXT NOT NULL
        );
        """
    )
    cur.executemany(
        "INSERT INTO companies VALUES (?, ?, ?, ?)",
        [
            (1, "Harbourline Maritime Group", "Sydney", 4),
            (2, "Pacific Dredge & Civil", "Newcastle", 6),
            (3, "Tasman Port Works", "Melbourne", 5),
            (4, "Coral Coast Engineering", "Brisbane", 3),
        ],
    )
    cur.executemany(
        "INSERT INTO bids VALUES (?, ?, ?, ?, ?, ?, ?)",
        [
            (1, 1, "W4-019", 84.5, 57.5, "Yes", "2026-10-14"),
            (2, 2, "W4-019", 79.2, 0.0, "No", "2026-09-02"),
            (3, 3, "W4-019", 81.8, 0.0, "No", "2026-09-02"),
            (4, 4, "W4-019", 88.4, 0.0, "No", "2026-09-02"),
            (5, 1, "W2-008", 41.0, 14.2, "Yes", "2025-06-18"),
            (6, 2, "W2-008", 42.5, 0.0, "No", "2025-05-12"),
        ],
    )
    cur.executemany(
        "INSERT INTO donations VALUES (?, ?, ?, ?, ?)",
        [
            (1, 1, "2024-25", 185000, "Maritime Policy Forum"),
            (2, 1, "2025-26", 240000, "State Infrastructure Trust"),
            (3, 2, "2025-26", 15000, "Regional Ports Assoc"),
            (4, 3, "2025-26", 10000, "Regional Ports Assoc"),
            (5, 4, "2024-25", 22000, "Industry Dinner Fund"),
        ],
    )
    conn.commit()
    conn.close()
    print(f"Wrote {os.path.relpath(db_path, REPO_ROOT)} ({os.path.getsize(db_path):,} B)")

    # Hearing video project frames + audio
    clips_dir = os.path.join(base, "hearing", "clips")
    audio_dir = os.path.join(base, "hearing", "audio")
    os.makedirs(clips_dir, exist_ok=True)
    os.makedirs(audio_dir, exist_ok=True)

    # Frame 1: cam_chair.png (1280x720 scaled canvas 640x360 -> 960px PNG)
    f1 = Canvas(640, 360)
    f1.rect(0, 0, 640, 360, fill=hex_rgb("#1e293b"))
    for x in (60, 260, 460):
        f1.rect(x, 42, 120, 210, fill=hex_rgb("#2c3b52"))
    f1.rect(0, 248, 640, 112, fill=hex_rgb("#111827"))
    f1.rect(0, 246, 640, 4, fill=hex_rgb("#d97706"))
    f1.rect(200, 192, 240, 56, fill=hex_rgb("#6b462b"), stroke=hex_rgb("#9a673f"), lw=1.5)
    f1.circle(320, 148, 22, fill=hex_rgb("#cbd5e1"))
    f1.poly([(284, 192), (294, 170), (346, 170), (356, 192)], fill=hex_rgb("#334155"))
    f1.circle(32, 26, 6, fill=hex_rgb("#ef4444"))
    f1.text("REC  CAM A · SENATE COMMITTEE ROOM 2S1", 46, 30, size=10.0, color=(0.9, 0.92, 0.95), bold=True)
    render_canvas_png(f1, os.path.join(clips_dir, "cam_chair.png"), max_dim=960)

    # Frame 2: testimony.png (broadcast audio waveform desk)
    f2 = Canvas(640, 360)
    f2.rect(0, 0, 640, 360, fill=hex_rgb("#141b26"))
    f2.rect(48, 92, 544, 152, fill=hex_rgb("#1e293b"), stroke=hex_rgb("#475569"), lw=1.2)
    f2.line(58, 168, 582, 168, stroke=hex_rgb("#334155"), lw=0.8)
    for i in range(68):
        amp = 10 + 48 * abs(math.sin(i * 0.37) * math.cos(i * 0.14))
        x = 66 + i * 7.5
        col = hex_rgb("#f59e0b") if 22 <= i <= 46 else hex_rgb("#38bdf8")
        f2.rect(x, 168 - amp, 4.5, amp * 2, fill=col)
    f2.circle(32, 26, 6, fill=hex_rgb("#ef4444"))
    f2.text("HANSARD AUDIO · WITNESS STATEMENT (01:18)", 46, 30, size=10.0, color=(0.9, 0.92, 0.95), bold=True)
    f2.text("DEPUTY SECRETARY — PROCUREMENT DIVISION", 62, 114, size=9.0, color=hex_rgb("#94a3b8"), bold=True)
    render_canvas_png(f2, os.path.join(clips_dir, "testimony.png"), max_dim=960)

    # Frame 3: port_aerial.png (dusk harbour berth & gantry crane)
    f3 = Canvas(640, 360)
    f3.rect(0, 0, 640, 210, fill=hex_rgb("#1e3a4c"))
    f3.rect(0, 210, 640, 150, fill=hex_rgb("#0f222e"))
    for wy in (235, 265, 298, 330):
        f3.line(40, wy, 600, wy, stroke=hex_rgb("#1e4459"), lw=1.0, dash="18 14")
    # Quay apron & container blocks
    f3.rect(40, 180, 560, 34, fill=hex_rgb("#475569"))
    f3.rect(76, 148, 190, 32, fill=hex_rgb("#334155"))
    f3.rect(290, 142, 175, 38, fill=hex_rgb("#c2410c"))
    # Gantry crane
    f3.rect(340, 74, 12, 108, fill=hex_rgb("#f59e0b"))
    f3.rect(402, 74, 12, 108, fill=hex_rgb("#f59e0b"))
    f3.rect(292, 74, 176, 10, fill=hex_rgb("#f59e0b"))
    f3.circle(32, 26, 6, fill=hex_rgb("#22c55e"))
    f3.text("SITE FILE · WHARF 4 DEEP-WATER BERTH", 46, 30, size=10.0, color=(0.9, 0.95, 0.96), bold=True)
    render_canvas_png(f3, os.path.join(clips_dir, "port_aerial.png"), max_dim=960)

    hansard_m4a = os.path.join(audio_dir, "hansard.m4a")
    subprocess.run(
        [
            "ffmpeg", "-y", "-loglevel", "error",
            "-f", "lavfi", "-i",
            "aevalsrc='0.26*(sin(2*PI*185*t)+0.42*sin(2*PI*370*t)+0.22*sin(2*PI*555*t))*max(0,sin(2*PI*1.5*t)*cos(2*PI*0.35*t)+0.35*sin(2*PI*3.0*t))':s=44100:d=18",
            "-c:a", "aac", "-b:a", "64k", hansard_m4a,
        ],
        check=True,
    )
    print(f"Wrote {os.path.relpath(hansard_m4a, REPO_ROOT)} ({os.path.getsize(hansard_m4a):,} B)")


# ---------------------------------------------------------------------------
# 4. Creek Audit: 4 field-station inspection photos
# ---------------------------------------------------------------------------

def build_creek_assets() -> None:
    photos_dir = os.path.join(EXAMPLES_ROOT, "creek-audit", "photos")
    stations = [
        ("station-1-weir.png", "STATION BC-01 · UPPER WEIR", "Turbidity 8.4 NTU · CLEAR", "#0284c7", "#38bdf8", "#16a34a"),
        ("station-2-bridge.png", "STATION BC-02 · OLD MILL BRIDGE", "Turbidity 14.2 NTU · NOMINAL", "#0369a1", "#60a5fa", "#22c55e"),
        ("station-3-culvert.png", "STATION BC-03 · QUARRY CULVERT", "Turbidity 46.8 NTU · EXCEEDANCE", "#92400e", "#d97706", "#ef4444"),
        ("station-4-outfall.png", "STATION BC-04 · STORMWATER OUTFALL", "Turbidity 61.5 NTU · ACTION REQ", "#78350f", "#b45309", "#dc2626"),
    ]
    for fname, title, status, water_dark, water_light, badge_col in stations:
        c = Canvas(640, 420)
        # Sky & riparian bank
        c.rect(0, 0, 640, 170, fill=hex_rgb("#bae6fd"))
        c.poly([(0, 170), (140, 128), (340, 152), (520, 120), (640, 158), (640, 220), (0, 220)], fill=hex_rgb("#4d7c0f"))
        c.poly([(0, 195), (210, 172), (430, 188), (640, 175), (640, 240), (0, 240)], fill=hex_rgb("#3f6212"))
        # Water channel
        c.rect(0, 220, 640, 200, fill=hex_rgb(water_dark))
        c.poly([(60, 220), (580, 220), (640, 420), (0, 420)], fill=hex_rgb(water_light))
        # Ripples
        for ry in (260, 305, 355):
            c.line(80, ry, 540, ry, stroke=(1.0, 1.0, 1.0), lw=0.8, dash="22 18")
        # Concrete culvert / weir structure
        c.rect(225, 165, 190, 68, fill=hex_rgb("#cbd5e1"), stroke=hex_rgb("#475569"), lw=2.0)
        c.circle(320, 204, 24, fill=hex_rgb("#1e293b"), stroke=hex_rgb("#64748b"), lw=2.5)
        # Header & status badges (centered inside central square for clean gallery crops)
        c.rect(170, 18, 300, 30, fill=hex_rgb("#0f172a"))
        c.text(title, 186, 37, size=10.0, color=(0.96, 0.97, 0.99), bold=True)
        c.rect(182, 368, 276, 32, fill=hex_rgb(badge_col))
        c.text(status, 198, 388, size=10.0, color=(1.0, 1.0, 1.0), bold=True)
        render_canvas_png(c, os.path.join(photos_dir, fname), max_dim=720)


# ---------------------------------------------------------------------------
# 5. Product Launch: customer-call.m4a + funnel.db + promo/ + poster/
# ---------------------------------------------------------------------------

def build_launch_assets() -> None:
    base = os.path.join(EXAMPLES_ROOT, "product-launch")
    os.makedirs(base, exist_ok=True)

    # Voice memo clip
    call_m4a = os.path.join(base, "customer-call.m4a")
    subprocess.run(
        [
            "ffmpeg", "-y", "-loglevel", "error",
            "-f", "lavfi", "-i",
            "aevalsrc='0.24*(sin(2*PI*220*t)+0.4*sin(2*PI*440*t))*max(0,sin(2*PI*2.1*t)*cos(2*PI*0.4*t)+0.3)':s=44100:d=12",
            "-c:a", "aac", "-b:a", "64k", call_m4a,
        ],
        check=True,
    )
    print(f"Wrote {os.path.relpath(call_m4a, REPO_ROOT)} ({os.path.getsize(call_m4a):,} B)")

    # SQLite database: funnel.db
    db_path = os.path.join(base, "funnel.db")
    if os.path.exists(db_path):
        os.remove(db_path)
    conn = sqlite3.connect(db_path)
    cur = conn.cursor()
    cur.execute("PRAGMA foreign_keys = ON")
    cur.executescript(
        """
        CREATE TABLE campaigns (
            id INTEGER PRIMARY KEY,
            channel TEXT NOT NULL,
            spend_usd INTEGER NOT NULL,
            owner TEXT NOT NULL
        );
        CREATE TABLE signups (
            id INTEGER PRIMARY KEY,
            campaign_id INTEGER NOT NULL REFERENCES campaigns(id),
            team_name TEXT NOT NULL,
            seats INTEGER NOT NULL,
            activated INTEGER NOT NULL,
            plan_mrr INTEGER NOT NULL
        );
        """
    )
    cur.executemany(
        "INSERT INTO campaigns VALUES (?, ?, ?, ?)",
        [
            (1, "Product Hunt", 1200, "Sienna"),
            (2, "Docs & Changelog", 400, "Marcus"),
            (3, "Partner Webinar", 2800, "Sienna"),
            (4, "Paid Search", 4500, "Priya"),
        ],
    )
    cur.executemany(
        "INSERT INTO signups VALUES (?, ?, ?, ?, ?, ?)",
        [
            (1, 1, "Northstar Labs", 8, 1, 240),
            (2, 1, "Kestrel Studio", 5, 1, 150),
            (3, 1, "Helix Ops", 12, 1, 360),
            (4, 1, "Redwood AI", 4, 0, 0),
            (5, 2, "Cinder Systems", 15, 1, 450),
            (6, 2, "Bramble Data", 9, 1, 270),
            (7, 2, "Opal Works", 6, 1, 180),
            (8, 3, "Vanguard Freight", 22, 1, 660),
            (9, 3, "Harbour Grid", 18, 1, 540),
            (10, 3, "Solstice Bio", 10, 0, 0),
            (11, 4, "Apex Retail", 7, 1, 210),
            (12, 4, "Metro Legal", 5, 0, 0),
            (13, 4, "Clearway Health", 6, 0, 0),
        ],
    )
    conn.commit()
    conn.close()
    print(f"Wrote {os.path.relpath(db_path, REPO_ROOT)} ({os.path.getsize(db_path):,} B)")

    # Promo video clips + ambient bed
    promo_clips = os.path.join(base, "promo", "clips")
    promo_audio = os.path.join(base, "promo", "audio")
    os.makedirs(promo_clips, exist_ok=True)
    os.makedirs(promo_audio, exist_ok=True)

    # Promo frame 1: intro.png
    p1 = Canvas(640, 360)
    p1.rect(0, 0, 640, 360, fill=hex_rgb("#0f172a"))
    p1.circle(520, 70, 140, fill=hex_rgb("#1e3a8a"))
    p1.circle(110, 320, 120, fill=hex_rgb("#312e81"))
    p1.rect(64, 68, 512, 224, fill=hex_rgb("#111827"), stroke=hex_rgb("#334155"), lw=1.5)
    p1.text("RELAY v2", 96, 152, size=34.0, color=(0.98, 0.99, 1.0), bold=True)
    p1.text("Zero-latency sync for distributed engineering teams.", 96, 192, size=14.0, color=hex_rgb("#93c5fd"))
    p1.rect(96, 222, 136, 30, fill=hex_rgb("#2563eb"))
    p1.text("PUBLIC LAUNCH · DEC 15", 108, 241, size=9.5, color=(1.0, 1.0, 1.0), bold=True)
    render_canvas_png(p1, os.path.join(promo_clips, "intro.png"), max_dim=960)

    # Promo frame 2: dashboard.png
    p2 = Canvas(640, 360)
    p2.rect(0, 0, 640, 360, fill=hex_rgb("#0b1120"))
    p2.rect(36, 34, 568, 292, fill=hex_rgb("#1e293b"), stroke=hex_rgb("#334155"), lw=1.5)
    p2.rect(36, 34, 568, 34, fill=hex_rgb("#0f172a"))
    p2.circle(56, 51, 5, fill=hex_rgb("#ef4444"))
    p2.circle(72, 51, 5, fill=hex_rgb("#f59e0b"))
    p2.circle(88, 51, 5, fill=hex_rgb("#22c55e"))
    p2.text("Relay v2 — Live Sync Engine", 242, 55, size=10.5, color=hex_rgb("#cbd5e1"), bold=True)
    # Three metric cards
    cards = [("P99 LATENCY", "14 ms", "#22c55e"), ("ACTIVATION", "77 %", "#38bdf8"), ("BETA MRR", "$3,060", "#a78bfa")]
    for idx, (k, v, col) in enumerate(cards):
        cx = 58 + idx * 180
        p2.rect(cx, 88, 162, 74, fill=hex_rgb("#0f172a"), stroke=hex_rgb("#334155"), lw=1.0)
        p2.text(k, cx + 14, 110, size=8.5, color=hex_rgb("#94a3b8"), bold=True)
        p2.text(v, cx + 14, 144, size=22.0, color=hex_rgb(col), bold=True)
    # Bar chart graphic
    heights = [38, 52, 68, 86, 108, 122]
    for i, h in enumerate(heights):
        p2.rect(72 + i * 84, 304 - h, 52, h, fill=hex_rgb("#3b82f6") if i < 5 else hex_rgb("#22c55e"))
    render_canvas_png(p2, os.path.join(promo_clips, "dashboard.png"), max_dim=960)

    # Promo frame 3: workflow.png
    p3 = Canvas(640, 360)
    p3.rect(0, 0, 640, 360, fill=hex_rgb("#0f172a"))
    nodes = [("Capture", 68, "#38bdf8"), ("Sync Edge", 248, "#818cf8"), ("Ship", 428, "#34d399")]
    for label, nx, col in nodes:
        p3.rect(nx, 126, 144, 104, fill=hex_rgb("#1e293b"), stroke=hex_rgb(col), lw=2.2)
        p3.text(label, nx + 34, 184, size=15.0, color=(0.98, 0.99, 1.0), bold=True)
    p3.line(212, 178, 248, 178, stroke=hex_rgb("#94a3b8"), lw=2.5)
    p3.line(392, 178, 428, 178, stroke=hex_rgb("#94a3b8"), lw=2.5)
    p3.text("ONE PROTOCOL · EVERY CLIENT IN SYNC", 174, 278, size=12.0, color=hex_rgb("#94a3b8"), bold=True)
    render_canvas_png(p3, os.path.join(promo_clips, "workflow.png"), max_dim=960)

    bed_m4a = os.path.join(promo_audio, "bed.m4a")
    subprocess.run(
        [
            "ffmpeg", "-y", "-loglevel", "error",
            "-f", "lavfi", "-i",
            "aevalsrc='0.14*(sin(2*PI*220*t)+0.6*sin(2*PI*277.18*t)+0.5*sin(2*PI*329.63*t))*(0.7+0.3*sin(2*PI*0.25*t))':s=44100:d=15",
            "-c:a", "aac", "-b:a", "64k", bed_m4a,
        ],
        check=True,
    )
    print(f"Wrote {os.path.relpath(bed_m4a, REPO_ROOT)} ({os.path.getsize(bed_m4a):,} B)")

    # Campaign poster hero asset (for poster/project.art)
    hero = Canvas(960, 600)
    hero.rect(0, 0, 960, 600, fill=hex_rgb("#0b1120"))
    hero.circle(780, 120, 210, fill=hex_rgb("#1d4ed8"))
    hero.circle(180, 500, 190, fill=hex_rgb("#4338ca"))
    # Isometric-style stacked sync cards
    for idx, (ox, oy, col) in enumerate([(140, 140, "#1e293b"), (220, 180, "#24344d"), (300, 220, "#0f172a")]):
        hero.rect(ox, oy, 460, 250, fill=hex_rgb(col), stroke=hex_rgb("#60a5fa"), lw=2.0)
    hero.text("14 ms global sync", 342, 305, size=32.0, color=(0.98, 0.99, 1.0), bold=True)
    hero.text("Offline-first workspaces with conflict-free merges.", 342, 348, size=16.0, color=hex_rgb("#93c5fd"))
    for i in range(5):
        hero.rect(342 + i * 74, 386, 58, 34, fill=hex_rgb("#2563eb") if i < 4 else hex_rgb("#22c55e"))
    render_canvas_png(hero, os.path.join(base, "poster", "assets", "hero.png"), max_dim=960)


# ---------------------------------------------------------------------------
# 6. Harbour Festival: site-plan.pdf + poster/assets/harbour.png
# ---------------------------------------------------------------------------

def build_festival_assets() -> None:
    base = os.path.join(EXAMPLES_ROOT, "harbour-festival")
    W, H = 560.0, 360.0
    PT_PER_M = (72.0 / 2.54) / 2.0  # 14.173228 pt/m @ 1:200

    x0, y0 = 54.0, 54.0
    pw, ph = 32.0 * PT_PER_M, 16.0 * PT_PER_M  # 453.54 x 226.77
    x1, y1 = x0 + pw, y0 + ph

    c = Canvas(W, H)
    c.rect(0, 0, W, H, fill=(1.0, 1.0, 1.0))
    c.rect(16, 16, W - 32, H - 32, stroke=(0.76, 0.73, 0.68), lw=0.75)
    c.line(16, H - 42, W - 16, H - 42, stroke=(0.76, 0.73, 0.68), lw=0.5)

    # Harbour water band along north edge
    c.rect(24, 22, W - 48, 32, fill=hex_rgb("#dbeafe"), stroke=hex_rgb("#93c5fd"), lw=0.8)
    c.text("NEWCASTLE HARBOUR  —  WATERFRONT QUAY EDGE", 172, 41, size=8.0, color=hex_rgb("#1e40af"), bold=True)

    # Main promenade outline (snap target for perimeter fence!)
    c.rect(x0, y0, pw, ph, fill=hex_rgb("#faf8f5"), stroke=(0.20, 0.17, 0.14), lw=2.0)

    # Main crowd zone boundary (22m x 12m: x=68..380, y=82..252)
    c.rect(68.0, 82.0, 312.0, 170.0, stroke=hex_rgb("#64748b"), lw=0.9, dash="4 3")

    # Main Stage deck (6m x 8m: x=68..153, y=110..224)
    c.rect(68.0, 110.0, 85.0, 114.0, fill=hex_rgb("#e2e8f0"), stroke=(0.18, 0.16, 0.14), lw=1.6)
    c.text("MAIN", 95, 160, size=9.0, color=(0.15, 0.15, 0.15), bold=True)
    c.text("STAGE", 91, 173, size=9.0, color=(0.15, 0.15, 0.15), bold=True)

    # Food & craft stall bays on east apron
    for row in range(6):
        sy = 72.0 + row * 32.0
        c.rect(396.0, sy, 42.0, 24.0, fill=hex_rgb("#fef3c7"), stroke=hex_rgb("#b45309"), lw=0.8)
        c.rect(450.0, sy, 42.0, 24.0, fill=hex_rgb("#ffedd5"), stroke=hex_rgb("#c2410c"), lw=0.8)
    c.text("FOOD STALLS", 394, 65, size=6.8, color=hex_rgb("#92400e"), bold=True)
    c.text("CRAFT", 458, 65, size=6.8, color=hex_rgb("#9a3412"), bold=True)

    # Generator compound (south-west corner)
    c.rect(68.0, 256.0, 56.0, 18.0, fill=hex_rgb("#fee2e2"), stroke=hex_rgb("#b91c1c"), lw=0.9)
    c.text("GEN 60kVA", 74, 268, size=6.8, color=hex_rgb("#991b1b"), bold=True)

    # Entry gate (south centre)
    c.line(240.0, y1, 296.0, y1, stroke=(1.0, 1.0, 1.0), lw=3.0)
    c.text("MAIN ENTRY GATE", 232, y1 + 13, size=7.5, color=(0.22, 0.20, 0.18), bold=True)

    # North arrow
    nx, ny = 34.0, 74.0
    c.line(nx, ny + 22, nx, ny, stroke=(0.25, 0.22, 0.18), lw=1.0)
    c.poly([(nx - 4, ny + 7), (nx, ny), (nx + 4, ny + 7)], stroke=(0.25, 0.22, 0.18), lw=1.0, closed=False)
    c.text("N", nx - 3, ny - 5, size=8.5, color=(0.20, 0.18, 0.16), bold=True)

    c.text("MAIN CROWD ZONE  (22 m x 12 m GROSS)", 184, 168, size=8.0, color=hex_rgb("#475569"))
    c.text("HARBOUR LIGHTS NIGHT MARKET  |  HONEYSUCKLE PROMENADE  |  SCALE 1:200 @ A3", 26, H - 25, size=7.5, color=(0.30, 0.28, 0.25))
    c.text("OPS PLAN REV C", W - 98, H - 25, size=7.5, color=(0.40, 0.36, 0.32), bold=True)

    write_pdf(os.path.join(base, "site-plan.pdf"), [(W, H, c.ops)])

    # Twilight harbour lantern illustration for poster/project.art
    art = Canvas(960, 600)
    # Deep twilight sky bands
    art.rect(0, 0, 960, 360, fill=hex_rgb("#0f172a"))
    art.rect(0, 120, 960, 160, fill=hex_rgb("#1e293b"))
    art.rect(0, 240, 960, 120, fill=hex_rgb("#312e81"))
    # Sunset glow on horizon
    art.rect(0, 315, 960, 48, fill=hex_rgb("#9a3412"))
    # Harbour water
    art.rect(0, 360, 960, 240, fill=hex_rgb("#0c1d30"))
    # Waterfront skyline silhouettes
    for bx, bw, bh in [(40, 80, 95), (135, 110, 130), (270, 90, 85), (590, 120, 115), (735, 95, 145), (845, 85, 90)]:
        art.rect(bx, 360 - bh, bw, bh, fill=hex_rgb("#090f1a"))
    # String of warm glowing lanterns across the promenade
    art.line(60, 130, 900, 110, stroke=hex_rgb("#fbbf24"), lw=1.8)
    for i in range(9):
        lx = 110 + i * 92
        ly = 128 - i * 2 + int(18 * math.sin(i * 0.42))
        art.circle(lx, ly + 18, 22, fill=hex_rgb("#78350f"))
        art.circle(lx, ly + 18, 13, fill=hex_rgb("#f59e0b"))
        art.circle(lx, ly + 18, 6, fill=hex_rgb("#fef3c7"))
        # Water reflections
        art.rect(lx - 10, 395 + (i % 3) * 28, 20, 6, fill=hex_rgb("#f59e0b"))
        art.rect(lx - 6, 425 + (i % 3) * 28, 12, 4, fill=hex_rgb("#fde68a"))
    render_canvas_png(art, os.path.join(base, "poster", "assets", "harbour.png"), max_dim=960)


def main() -> None:
    build_solar_assets()
    # drone-gimbal/gimbal-yoke.sc is generated by build_gimbal.jl (SolidCraft)
    build_wharf_assets()
    build_creek_assets()
    build_launch_assets()
    build_festival_assets()

    total = 0
    for root, _, files in os.walk(EXAMPLES_ROOT):
        for fn in files:
            total += os.path.getsize(os.path.join(root, fn))
    print(f"\nAll assets generated. Total size in pages/usage examples/: {total / 1024:.1f} KB")


if __name__ == "__main__":
    main()
