#!/usr/bin/env python3
"""Puts the OpenAI Blossom and the ChatGPT Dots bot into one 24-unit frame.

The Dots outline is the Blossom's silhouette (IoU 0.991 at the same size and
angle), so both marks share it: the Blossom is centred at (12, 12) with its
silhouette 22 units wide, and the Dots icon is scaled so its outline lands
on that silhouette.

Usage: logo_paths.py BLOSSOM.svg DOTS.svg [--js] > blossom_paths.js
(--js wraps the JSON as a QML .pragma library module, `data`)
"""
import json, math, re, sys

BOX, SIZE = 24.0, 22.0
BLOSSOM_C, BLOSSOM_W = 358.0, 355.0          # 716 box, silhouette bbox
DOTS_C, DOTS_W = 10.0, 17.172                 # 20 box, outline bbox

def tokens(d):
    for m in re.finditer(r"[MmLlHhVvCcSsQqZz]|-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?", d):
        yield m.group(0)

def parse(d):
    """Absolute subpaths: [[('M',(x,y)), ('L',(x,y)), ('C',(x1,y1,x2,y2,x,y)), ('Z',)], ...]"""
    toks = list(tokens(d)); i = 0; cmd = None
    cur = (0.0, 0.0); start = cur; subs = []; sub = None; last_c2 = None
    def num():
        nonlocal i
        v = float(toks[i]); i += 1; return v
    while i < len(toks):
        if re.match(r"[A-Za-z]", toks[i]):
            cmd = toks[i]; i += 1
        rel = cmd.islower(); C = cmd.upper()
        ox, oy = cur if rel else (0.0, 0.0)
        if C == 'Z':
            sub.append(('Z',)); cur = start; subs.append(sub); sub = None; last_c2 = None
            continue
        if C == 'M':
            x, y = num() + ox, num() + oy
            sub = [('M', (x, y))]; cur = start = (x, y)
            cmd = 'l' if rel else 'L'; last_c2 = None
        elif C == 'L':
            x, y = num() + ox, num() + oy; sub.append(('L', (x, y))); cur = (x, y); last_c2 = None
        elif C == 'H':
            x = num() + (cur[0] if rel else 0); sub.append(('L', (x, cur[1]))); cur = (x, cur[1]); last_c2 = None
        elif C == 'V':
            y = num() + (cur[1] if rel else 0); sub.append(('L', (cur[0], y))); cur = (cur[0], y); last_c2 = None
        elif C == 'C':
            p = [num() + (ox if k % 2 == 0 else oy) for k in range(6)]
            sub.append(('C', tuple(p))); cur = (p[4], p[5]); last_c2 = (p[2], p[3])
        elif C == 'S':
            c1 = (2 * cur[0] - last_c2[0], 2 * cur[1] - last_c2[1]) if last_c2 else cur
            p = [num() + (ox if k % 2 == 0 else oy) for k in range(4)]
            sub.append(('C', (c1[0], c1[1], *p))); cur = (p[2], p[3]); last_c2 = (p[0], p[1])
        else:
            raise SystemExit(f"unsupported command {cmd}")
    if sub:
        subs.append(sub)
    return subs

def transform(subs, f):
    out = []
    for sub in subs:
        s = []
        for seg in sub:
            if seg[0] == 'Z':
                s.append(seg)
            else:
                pts = seg[1]
                q = []
                for k in range(0, len(pts), 2):
                    q.extend(f(pts[k], pts[k + 1]))
                s.append((seg[0], tuple(q)))
        out.append(s)
    return out

def to_d(subs):
    parts = []
    for sub in subs:
        for seg in sub:
            parts.append('Z' if seg[0] == 'Z' else seg[0] + ' '.join(f"{v:.4f}".rstrip('0').rstrip('.') for v in seg[1]))
    return ''.join(parts)

def points(sub):
    return [seg[1][-2:] for seg in sub if seg[0] != 'Z']

def bbox(subs):
    xs = [p[0] for s in subs for p in points(s)]; ys = [p[1] for s in subs for p in points(s)]
    return min(xs), min(ys), max(xs), max(ys)

k = SIZE / BLOSSOM_W
fb = lambda x, y: (BOX / 2 + (x - BLOSSOM_C) * k, BOX / 2 + (y - BLOSSOM_C) * k)
kd = SIZE / DOTS_W
fd = lambda x, y: (BOX / 2 + (x - DOTS_C) * kd, BOX / 2 + (y - DOTS_C) * kd)

blossom_d = re.search(r' d="([^"]+)"', open(sys.argv[1]).read()).group(1)
dots_ds = re.findall(r' d="([^"]+)"', open(sys.argv[2]).read())
bl = transform(parse(blossom_d), fb)
silhouette, holes = bl[0], bl[1:]
hexagon = next(h for h in holes if sum(1 for s in h if s[0] == 'C') == 0)
slots = [h for h in holes if h is not hexagon]

# the aperture: centre and apothem of the hexagon
hp = points(hexagon)[:6]
cx = sum(p[0] for p in hp) / 6; cy = sum(p[1] for p in hp) / 6
edges = [(hp[i], hp[(i + 1) % 6]) for i in range(6)]
def edge_normal(e):
    mx, my = (e[0][0] + e[1][0]) / 2 - cx, (e[0][1] + e[1][1]) / 2 - cy
    n = math.hypot(mx, my); return (mx / n, my / n), n
apothem = edge_normal(edges[0])[1]

# each slot's long straight side runs parallel to one hexagon edge, a band
# width further out: that edge is the blade the slot belongs to
slot_info = []
for s in slots:
    best = None
    prev = None
    for seg in s:
        if seg[0] in 'ML':
            p = seg[1][-2:]
            if seg[0] == 'L' and prev:
                L = math.hypot(p[0] - prev[0], p[1] - prev[1])
                if not best or L > best[0]:
                    best = (L, prev, p)
            prev = p
        elif seg[0] == 'C':
            prev = seg[1][-2:]
    _, a, b = best
    mid = ((a[0] + b[0]) / 2 - cx, (a[1] + b[1]) / 2 - cy)
    d = (b[0] - a[0], b[1] - a[1])
    cands = []
    for e in edges:
        (nx, ny), _ = edge_normal(e)
        par = abs(d[0] * nx + d[1] * ny) / math.hypot(*d)      # 0 when parallel
        side = mid[0] * nx + mid[1] * ny                        # distance along the normal
        cands.append((round(par, 3), -side, (nx, ny), side))
    par, _, n, dist = min(cands)
    pts = points(s)
    sx = sum(p[0] for p in pts) / len(pts); sy = sum(p[1] for p in pts) / len(pts)
    slot_info.append({"path": to_d([s]), "normal": [round(n[0], 5), round(n[1], 5)],
                      "offset": round(dist - apothem, 4), "centroid": [round(sx, 4), round(sy, 4)]})

dots_outline = transform(parse(dots_ds[2]), fd)
outer, inner = dots_outline[0], dots_outline[1]
eyes = []
for d in dots_ds[:2]:
    e = transform(parse(d), fd)
    x0, y0, x1, y1 = bbox(e)
    eyes.append({"path": to_d(e), "center": [round((x0 + x1) / 2, 4), round((y0 + y1) / 2, 4)],
                 "size": [round(x1 - x0, 4), round(y1 - y0, 4)]})

out = {
    "box": BOX,
    "silhouette": to_d([silhouette]),
    "hexagon": to_d([hexagon]),
    "center": [round(cx, 4), round(cy, 4)],
    "apothem": round(apothem, 4),
    "slots": slot_info,
    "dotsOuter": to_d([outer]),
    "inner": to_d([inner]),
    "eyes": eyes,
    "silhouetteBox": [round(v, 3) for v in bbox([silhouette])],
    "dotsOuterBox": [round(v, 3) for v in bbox([outer])],
    "innerBox": [round(v, 3) for v in bbox([inner])],
}
if "--js" in sys.argv:
    print(".pragma library")
    print("// Generated by tools/logo_paths.py from the OpenAI Blossom and the ChatGPT")
    print("// Dots icon; 24-unit frame, both marks sharing one silhouette.")
    print("var data = " + json.dumps(out, indent=1) + ";")
else:
    json.dump(out, sys.stdout, indent=1)
