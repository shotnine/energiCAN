#!/usr/bin/env python3
"""App Store header art for energiCAN. Writes SVG + PNG for each size.

Usage: python3 make_header.py  (needs rsvg-convert)
"""
import os, subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
SIZES = [(5244, 2950), (3840, 1646)]
GREEN_TOP, GREEN_BOT = "#7CFF5B", "#22C232"


def svg(W, H, text=True):
    s = H / 1000.0                       # layout unit: 1000 = full height
    cy = H * 0.5
    # Everything is sized from the ring radius r so the group fits the frame.
    # Widths measured with Pillow: "energiCAN" in Open Sans ExtraBold = 5.516 em.
    F_R, GAP_R, WORD_EM = 0.95, 0.42, 5.516
    group_r = 2 + GAP_R + F_R * WORD_EM if text else 2
    r = min(0.62 * W / group_r, 0.21 * H) if text else 0.3 * H
    stroke = r * 58 / 368
    gap = GAP_R * r
    F = F_R * r
    word_w = F * WORD_EM - 8 * F / 1000 * 8
    group_w = 2 * r + gap + word_w if text else 2 * r
    cx = W / 2 - group_w / 2 + r
    k = r / 368                          # icon units -> px
    ix = lambda x: cx + (x - 512) * k
    iy = lambda y: cy + (y - 512) * k

    # Pulse line: edge to edge, with the icon's spike inside the ring.
    base = iy(540)
    left = [(0, base), (ix(360), base), (ix(400), iy(470)), (ix(440), iy(600)), (ix(470), base)]
    tx = cx + r + gap
    right = [(ix(600), base), ((tx - 0.12 * r) if text else W, base)]
    tail = [(tx + word_w + 0.15 * r, base), (W, base)]
    pts = lambda p: " ".join(f"{x:.1f},{y:.1f}" for x, y in p)
    bolt = [(560, 228), (452, 560), (528, 560), (476, 800), (640, 450), (560, 450), (612, 228)]
    lw = 46 * k

    # Faint CAN square-wave traces in the background.
    waves = []
    for i, (yy, amp, per, op) in enumerate([(0.18, 22, 90, .07), (0.83, 26, 120, .06), (0.30, 14, 60, .04), (0.70, 16, 75, .04)]):
        y0, a, p = H * yy, amp * s, per * s
        x, d, hi = 0.0, [f"M0,{y0:.1f}"], False
        bits = [1,0,1,1,0,0,1,0,1,0,0,1,1,1,0,1,0,0,1,0,1,1,0,1]
        j = i * 5
        while x < W:
            b = bits[j % len(bits)]; j += 1
            y = y0 - a if b else y0 + a
            d.append(f"V{y:.1f}H{x + p:.1f}")
            x += p
        waves.append(f'<path d="{"".join(d)}" fill="none" stroke="{GREEN_BOT}" stroke-opacity="{op}" stroke-width="{3*s:.1f}"/>')

    words = ""
    if text:
        words = f'''
  <text x="{tx:.1f}" y="{cy + 0.20*F:.1f}" font-family="Open Sans" font-weight="800" font-size="{F:.1f}" letter-spacing="{-0.008*F:.1f}" fill="#FFFFFF">energi<tspan fill="url(#gt)">CAN</tspan></text>
  <text x="{tx + 0.03*F:.1f}" y="{cy + 0.74*F:.1f}" font-family="Open Sans" font-weight="600" font-size="{0.232*r:.1f}" fill="#9FB89A">Live dashboard for your electric motorcycle</text>'''

    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">
  <defs>
    <radialGradient id="bg" cx="{cx/W:.3f}" cy="0.5" r="0.9">
      <stop offset="0" stop-color="#132313"/>
      <stop offset="0.55" stop-color="#060B06"/>
      <stop offset="1" stop-color="#000000"/>
    </radialGradient>
    <linearGradient id="g" gradientUnits="userSpaceOnUse" x1="0" y1="{cy-r:.1f}" x2="0" y2="{cy+r:.1f}">
      <stop offset="0" stop-color="{GREEN_TOP}"/><stop offset="1" stop-color="{GREEN_BOT}"/>
    </linearGradient>
    <linearGradient id="gt" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="{GREEN_TOP}"/><stop offset="1" stop-color="{GREEN_BOT}"/>
    </linearGradient>
    <linearGradient id="fade" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="{W}" y2="0">
      <stop offset="0" stop-color="{GREEN_BOT}" stop-opacity="0"/>
      <stop offset="0.25" stop-color="{GREEN_BOT}" stop-opacity="0.55"/>
      <stop offset="{cx/W:.3f}" stop-color="{GREEN_TOP}" stop-opacity="1"/>
      <stop offset="0.85" stop-color="{GREEN_BOT}" stop-opacity="0.45"/>
      <stop offset="1" stop-color="{GREEN_BOT}" stop-opacity="0"/>
    </linearGradient>
    <filter id="glow" x="-50%" y="-50%" width="200%" height="200%">
      <feGaussianBlur stdDeviation="{28*s:.1f}"/>
    </filter>
  </defs>
  <rect width="{W}" height="{H}" fill="url(#bg)"/>
  {"".join(waves)}
  <g filter="url(#glow)" opacity="0.55">
    <circle cx="{cx:.1f}" cy="{cy:.1f}" r="{r:.1f}" fill="none" stroke="{GREEN_BOT}" stroke-width="{stroke:.1f}"/>
    <polygon points="{pts([(ix(x), iy(y)) for x, y in bolt])}" fill="{GREEN_BOT}"/>
  </g>
  <polyline points="{pts(left)}" fill="none" stroke="url(#fade)" stroke-width="{lw:.1f}" stroke-linecap="round" stroke-linejoin="round"/>
  <polyline points="{pts(right)}" fill="none" stroke="url(#fade)" stroke-width="{lw:.1f}" stroke-linecap="round" stroke-linejoin="round"/>
  {f'<polyline points="{pts(tail)}" fill="none" stroke="url(#fade)" stroke-width="{lw:.1f}" stroke-linecap="round"/>' if text else ""}
  <circle cx="{cx:.1f}" cy="{cy:.1f}" r="{r:.1f}" fill="none" stroke="url(#g)" stroke-width="{stroke:.1f}"/>
  <polygon points="{pts([(ix(x), iy(y)) for x, y in bolt])}" fill="url(#g)" stroke="url(#g)" stroke-width="{10*k:.1f}" stroke-linejoin="round"/>{words}
</svg>
'''


for W, H in SIZES:
    for text in (True, False):
        name = f"header-{W}x{H}{'' if text else '-notext'}"
        p = os.path.join(HERE, name + ".svg")
        with open(p, "w") as f:
            f.write(svg(W, H, text))
        subprocess.run(["rsvg-convert", "-o", os.path.join(HERE, name + ".png"), p], check=True)
        print(name + ".png")
