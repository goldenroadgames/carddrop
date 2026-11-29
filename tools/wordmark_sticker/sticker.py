import json, sys
from shapely.geometry import Polygon
from shapely.ops import unary_union

CLOSE = float(sys.argv[1])   # gaps up to 2*CLOSE (in 1/1000 em) between letters are closed
HALO = float(sys.argv[2])    # how far the white extends past the letters
contours = json.load(open("contours.json"))
polys = [Polygon(c).buffer(0) for c in contours if len(c) >= 3]
letters = unary_union(polys)
closed = letters.buffer(CLOSE, join_style=1, resolution=24).buffer(-CLOSE, join_style=1, resolution=24)
# drop every hole: one solid object
def fill(g):
    parts = list(g.geoms) if hasattr(g, "geoms") else [g]
    return unary_union([Polygon(p.exterior) for p in parts])
solid = fill(closed)
sticker = solid.buffer(HALO, join_style=1, resolution=24)
sticker = fill(sticker).simplify(0.6)
parts = list(sticker.geoms) if hasattr(sticker, "geoms") else [sticker]
print("parts:", len(parts), "points:", sum(len(p.exterior.coords) for p in parts), "bounds:", sticker.bounds)
d = ""
for p in parts:
    pts = list(p.exterior.coords)[:-1]
    d += "M" + " L".join(f"{x:.1f} {y:.1f}" for x, y in pts) + " Z "
open("sticker_path.txt", "w").write(d.strip())
