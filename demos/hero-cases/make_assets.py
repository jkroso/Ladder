#!/usr/bin/env python3
"""Generate clean, real assets for the five hero demo workspaces:
1. solar/roof.pdf  — Crisp 1:100 architectural roof plan (vector PDF, 792x504 pt)
2. hearing/clips/*.mp4 & audio/hansard.m4a — Broadcast-style inquiry clips & audio
"""
import math, os, subprocess

ROOT = os.path.dirname(os.path.abspath(__file__))

def build_roof_pdf(out_path):
    """Build a crisp 1:100 architectural roof plan PDF (792 x 504 pt, landscape).
    At 1:100 scale, 1 metre = 10 mm = 28.3465 pt.
    House roof: 11.80 m x 6.40 m -> 334.5 pt x 181.4 pt (Wait: at 1:100, 11.8m is 11.8cm = 334.5pt;
    let's use a 520 x 340 pt sheet so the 11.80m x 7.20m roof fills the page nicely at 1:100!).
    Wait: 520 x 340 pt at 1:100 = 18.34 m x 11.99 m paper -> an 11.80m x 7.20m roof (334.5 x 204.1 pt)
    fills ~64% of the width and ~60% of the height cleanly with architectural title block!
    PDF origin is bottom-left; Ladder takeoff coordinates are top-left (y_top = H - y_pdf).
    """
    W, H = 520.0, 340.0
    PT_PER_M = 72.0 / 2.54  # 28.3464567 pt per m at 1:100

    # Roof rectangle in top-left coords: 11.80m wide x 7.20m deep
    rw = 11.80 * PT_PER_M   # 334.49 pt
    rh = 7.20 * PT_PER_M    # 204.09 pt
    x0 = 92.0               # left wall
    y0_top = 56.0           # north eave (top-left coord)
    x1 = x0 + rw            # 426.49
    y1_top = y0_top + rh    # 260.09
    ymid_top = y0_top + rh / 2.0  # 158.05 (ridge)

    # Skylight on north pitch (top-left coords): 2.2m x 1.3m
    sk_x0 = x0 + 3.2 * PT_PER_M
    sk_y0 = y0_top + 0.55 * PT_PER_M
    sk_w = 2.2 * PT_PER_M
    sk_h = 1.3 * PT_PER_M

    def py(y_top):
        return H - y_top

    ops = []
    # White paper background
    ops.append("1 1 1 rg 0 0 %.2f %.2f re f" % (W, H))

    # Subtle architectural border & title block
    ops.append("0.78 0.75 0.70 RG 0.75 w 16 16 %.2f %.2f re S" % (W - 32, H - 32))
    ops.append("0.78 0.75 0.70 RG 0.5 w 16 44 m %.2f 44 l S" % (W - 16))

    # Faint eaves overhang (dashed)
    e = 9.0
    ops.append("q [3 2] 0 d 0.45 0.41 0.36 RG 0.7 w %.2f %.2f %.2f %.2f re S Q" % (
        x0 - e, py(y1_top + e), rw + 2*e, rh + 2*e))

    # Subtle north/south roof slope lines (hip lines + rafters hints)
    ops.append("0.68 0.64 0.58 RG 0.6 w")
    hip = 42.0
    ops.append("%.2f %.2f m %.2f %.2f l %.2f %.2f l S" % (x0, py(y0_top), x0 + hip, py(ymid_top), x0, py(y1_top)))
    ops.append("%.2f %.2f m %.2f %.2f l %.2f %.2f l S" % (x1, py(y0_top), x1 - hip, py(ymid_top), x1, py(y1_top)))

    # Main roof outline (crisp vector edges for Ladder snap!)
    ops.append("0.20 0.17 0.14 RG 2.2 w %.2f %.2f %.2f %.2f re S" % (x0, py(y1_top), rw, rh))

    # Ridge line
    ops.append("0.20 0.17 0.14 RG 1.8 w %.2f %.2f m %.2f %.2f l S" % (x0 + hip, py(ymid_top), x1 - hip, py(ymid_top)))
    # Extend faint center ridge ticks to gable ends
    ops.append("q [2 2] 0 d 0.55 0.50 0.44 RG 0.6 w %.2f %.2f m %.2f %.2f l %.2f %.2f m %.2f %.2f l S Q" % (
        x0, py(ymid_top), x0 + hip, py(ymid_top), x1 - hip, py(ymid_top), x1, py(ymid_top)))

    # Skylight frame + diagonal glazing
    ops.append("0.97 0.96 0.93 rg %.2f %.2f %.2f %.2f re f" % (sk_x0, py(sk_y0 + sk_h), sk_w, sk_h))
    ops.append("0.20 0.17 0.14 RG 1.2 w %.2f %.2f %.2f %.2f re S" % (sk_x0, py(sk_y0 + sk_h), sk_w, sk_h))
    ops.append("0.55 0.51 0.45 RG 0.6 w %.2f %.2f m %.2f %.2f l %.2f %.2f m %.2f %.2f l S" % (
        sk_x0, py(sk_y0), sk_x0 + sk_w, py(sk_y0 + sk_h),
        sk_x0 + sk_w, py(sk_y0), sk_x0, py(sk_y0 + sk_h)))

    # Small plumbing vent on south pitch
    vx, vy_t, vr = x0 + 2.4 * PT_PER_M, ymid_top + 1.8 * PT_PER_M, 5.5
    ops.append("0.25 0.22 0.18 RG 0.9 w %.2f %.2f m %.2f %.2f l %.2f %.2f m %.2f %.2f l S" % (
        vx - vr, py(vy_t), vx + vr, py(vy_t), vx, py(vy_t - vr), vx, py(vy_t + vr)))
    # Circle approx via 4 cubic Beziers
    k = vr * 0.55228475
    vy = py(vy_t)
    ops.append("%.2f %.2f m %.2f %.2f %.2f %.2f %.2f %.2f c %.2f %.2f %.2f %.2f %.2f %.2f c %.2f %.2f %.2f %.2f %.2f %.2f c %.2f %.2f %.2f %.2f %.2f %.2f c S" % (
        vx + vr, vy,
        vx + vr, vy + k, vx + k, vy + vr, vx, vy + vr,
        vx - k, vy + vr, vx - vr, vy + k, vx - vr, vy,
        vx - vr, vy - k, vx - k, vy - vr, vx, vy - vr,
        vx + k, vy - vr, vx + vr, vy - k, vx + vr, vy))

    # North arrow (top-left inside border)
    nx, ny_t = 46.0, 56.0
    ops.append("0.25 0.22 0.18 RG 1.0 w %.2f %.2f m %.2f %.2f l %.2f %.2f m %.2f %.2f l %.2f %.2f l S" % (
        nx, py(ny_t + 22), nx, py(ny_t), nx - 4.5, py(ny_t + 7), nx, py(ny_t), nx + 4.5, py(ny_t + 7)))

    # Dimension lines (architectural reference)
    ops.append("0.48 0.44 0.39 RG 0.6 w")
    # Bottom width dimension
    ops.append("%.2f %.2f m %.2f %.2f l %.2f %.2f m %.2f %.2f l %.2f %.2f m %.2f %.2f l S" % (
        x0, py(y1_top + 22), x1, py(y1_top + 22),
        x0, py(y1_top + 17), x0, py(y1_top + 27),
        x1, py(y1_top + 17), x1, py(y1_top + 27)))

    # Text labels (Helvetica builtin Type1 font)
    def text(s, x, y_top, size=8.5, gray=0.35):
        esc = s.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
        ops.append("BT /F1 %.1f Tf %.2f %.2f %.2f rg %.2f %.2f Td (%s) Tj ET" % (size, gray, gray, gray, x, py(y_top), esc))

    text("N", nx - 3.0, ny_t - 5, 9.0, 0.22)
    text("NORTH PITCH  22 deg", x0 + rw/2 - 42, y0_top - 10, 7.5, 0.42)
    text("SOUTH PITCH  22 deg", x0 + rw/2 - 42, ymid_top + 56, 8.0, 0.48)
    text("SKYLIGHT", sk_x0 + 11, sk_y0 + sk_h/2 + 3, 7.0, 0.30)
    text("11.80 m", x0 + rw/2 - 16, y1_top + 33, 8.0, 0.35)
    text("48 BANKSIA RD  |  ROOF PLAN A-104  |  SCALE 1:100 @ A3", 28, H - 27, 7.5, 0.32)
    text("SOLAR SURVEY REV B", W - 116, H - 27, 7.5, 0.42)

    stream = "\n".join(ops).encode("ascii")

    # Assemble minimal valid PDF 1.4
    objs = []
    objs.append(b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
    objs.append(b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n")
    objs.append(
        ("3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 %.2f %.2f] "
         "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>\nendobj\n" % (W, H)).encode("ascii")
    )
    objs.append(
        ("4 0 obj\n<< /Length %d >>\nstream\n" % len(stream)).encode("ascii") + stream + b"\nendstream\nendobj\n"
    )
    objs.append(b"5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n")

    buf = bytearray(b"%PDF-1.4\n")
    offsets = [0]
    for o in objs:
        offsets.append(len(buf))
        buf.extend(o)
    xref = len(buf)
    buf.extend(("xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1)).encode("ascii"))
    for off in offsets[1:]:
        buf.extend(("%010d 00000 n \n" % off).encode("ascii"))
    buf.extend(("trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, xref)).encode("ascii"))

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "wb") as f:
        f.write(buf)
    print(f"Wrote {out_path} ({len(buf)} bytes)")
    print(f"  North pitch top-left coords: ({x0:.1f},{y0_top:.1f}) -> ({x1:.1f},{ymid_top:.1f})")
    print(f"  Skylight top-left coords:    ({sk_x0:.1f},{sk_y0:.1f}) -> ({sk_x0+sk_w:.1f},{sk_y0+sk_h:.1f})")
    print(f"  Ridge top-left coords:       ({x0:.1f},{ymid_top:.1f}) -> ({x1:.1f},{ymid_top:.1f})")

def build_hearing_media(hearing_dir):
    clips_dir = os.path.join(hearing_dir, "clips")
    audio_dir = os.path.join(hearing_dir, "audio")
    os.makedirs(clips_dir, exist_ok=True)
    os.makedirs(audio_dir, exist_ok=True)

    # Generate speech-cadence modulated audio file so waveforms look realistic
    audio_out = os.path.join(audio_dir, "hansard.m4a")
    subprocess.run([
        "ffmpeg", "-y", "-loglevel", "error",
        "-f", "lavfi", "-i",
        "aevalsrc='0.28*(sin(2*PI*185*t)+0.45*sin(2*PI*370*t)+0.25*sin(2*PI*555*t))*max(0,sin(2*PI*1.6*t)*cos(2*PI*0.32*t)+0.35*sin(2*PI*3.1*t))':s=44100:d=18",
        "-c:a", "aac", "-b:a", "96k", audio_out
    ], check=True)
    print(f"Wrote {audio_out}")

    # Clip 1: Chamber Cam A — crisp slate-blue parliamentary chamber framing + warm podium lighting
    cam_chair = os.path.join(clips_dir, "cam_chair.mp4")
    subprocess.run([
        "ffmpeg", "-y", "-loglevel", "error",
        "-f", "lavfi", "-i", "color=c=0x263447:s=1280x720:r=24:d=5",
        "-vf", (
            "drawgrid=w=160:h=120:t=1:color=white@0.06,"
            "drawbox=x=110:y=90:w=210:h=420:color=0x34465e@0.7:t=fill,"
            "drawbox=x=535:y=90:w=210:h=420:color=0x34465e@0.7:t=fill,"
            "drawbox=x=960:y=90:w=210:h=420:color=0x34465e@0.7:t=fill,"
            "drawbox=x=0:y=495:w=1280:h=225:color=0x1a212d@0.95:t=fill,"
            "drawbox=x=0:y=495:w=1280:h=4:color=0xc97b42@0.95:t=fill,"
            "drawbox=x=420:y=385:w=440:h=110:color=0x5e412c@0.9:t=fill,"
            "drawbox=x=44:y=36:w=16:h=16:color=0xe05244:t=fill"
        ),
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "22", "-movflags", "+faststart",
        cam_chair
    ], check=True)
    print(f"Wrote {cam_chair}")

    # Clip 2: Witness testimony — rich warm broadcast studio frame with bright live animated waveform
    testimony = os.path.join(clips_dir, "testimony.mp4")
    subprocess.run([
        "ffmpeg", "-y", "-loglevel", "error",
        "-f", "lavfi", "-i", "color=c=0x1e2533:s=1280x720:r=24:d=8",
        "-i", audio_out,
        "-filter_complex", (
            "[1:a]atrim=0:8,showwaves=s=1040x240:mode=cline:rate=24:colors=0xf0a356[w];"
            "[0:v]drawgrid=w=128:h=120:t=1:color=white@0.06,"
            "drawbox=x=44:y=36:w=16:h=16:color=0xe05244:t=fill,"
            "drawbox=x=96:y=206:w=1088:h=276:color=0x263042@0.92:t=fill,"
            "drawbox=x=96:y=206:w=1088:h=276:color=0x6b7c99@0.75:t=2[bg];"
            "[bg][w]overlay=120:224[v]"
        ),
        "-map", "[v]", "-t", "8",
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "22", "-movflags", "+faststart",
        testimony
    ], check=True)
    print(f"Wrote {testimony}")

    # Clip 3: Port aerial — crisp dusk harbour blueprint / container berth & gantry crane
    port_aerial = os.path.join(clips_dir, "port_aerial.mp4")
    subprocess.run([
        "ffmpeg", "-y", "-loglevel", "error",
        "-f", "lavfi", "-i", "color=c=0x203845:s=1280x720:r=24:d=5",
        "-vf", (
            "drawgrid=w=96:h=96:t=1:color=0x8fd0e6@0.12,"
            "drawbox=x=0:y=420:w=1280:h=300:color=0x162933@0.94:t=fill,"
            "drawbox=x=120:y=350:w=440:h=70:color=0x3f6070@0.95:t=fill,"
            "drawbox=x=610:y=320:w=340:h=100:color=0xc97036@0.88:t=fill,"
            "drawbox=x=690:y=180:w=22:h=240:color=0xebd9be@0.85:t=fill,"
            "drawbox=x=610:y=180:w=280:h=18:color=0xebd9be@0.85:t=fill,"
            "drawbox=x=44:y=36:w=16:h=16:color=0x45c47c:t=fill"
        ),
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "22", "-movflags", "+faststart",
        port_aerial
    ], check=True)
    print(f"Wrote {port_aerial}")

if __name__ == "__main__":
    build_roof_pdf(os.path.join(ROOT, "solar", "roof.pdf"))
    build_hearing_media(os.path.join(ROOT, "hearing"))
