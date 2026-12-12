"""Passo 2 della presa delle dita: dal JSON di export.gd calcola, per ogni arma e mano, quanto spostare la mano e come
chiudere ogni dito perche' la pelle appoggi sull'arma senza entrarci. Scrive player/viewmodel/finger_grips.gd.
    python tools/finger_grips/solve.py <file.json> player/viewmodel/finger_grips.gd [armi,separate,da,virgola]
"""
import json
import sys
from concurrent.futures import ProcessPoolExecutor

import numpy as np

NAMES = ["index", "middle", "ring", "pinky", "thumb"]
LO = np.array([-0.09, -0.04, -0.11])          # riquadro attorno alla mano (spazio della mano: Y verso le dita)
HI = np.array([0.09, 0.21, 0.11])
STEP = 0.003
TOUCH = 0.0005                                # m di pelle che puo' affondare senza vedersi


def m34(a):
    return np.vstack([np.array(a, float).reshape(3, 4), [0, 0, 0, 1]])


def qmat(q):
    x, y, z, w = np.moveaxis(np.asarray(q, float), -1, 0)
    return np.stack([np.stack([1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)], -1),
                     np.stack([2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)], -1),
                     np.stack([2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)], -1)], -2)


def qmul(a, b):
    ax, ay, az, aw = np.moveaxis(np.asarray(a, float), -1, 0)
    bx, by, bz, bw = np.moveaxis(np.asarray(b, float), -1, 0)
    return np.stack([aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx,
                     aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz], -1)


def qaxis(axis, ang):
    ang = np.asarray(ang, float)
    return np.concatenate([np.sin(ang / 2)[..., None] * axis, np.cos(ang / 2)[..., None]], -1)


def mquat(m):
    w = np.sqrt(max(0, 1 + np.trace(m))) / 2
    if w > 1e-3:
        return np.array([m[2, 1] - m[1, 2], m[0, 2] - m[2, 0], m[1, 0] - m[0, 1], 4 * w * w]) / (4 * w)
    val, vec = np.linalg.eigh((m + m.T) / 2)
    return np.append(vec[:, -1], 0)


class Hand:
    def __init__(self, d):
        self.rest = [m34(a) for a in d["rest"]]
        self.bind = np.array([m34(a) for a in d["bind"]])
        self.v = np.array(d["verts"], float)
        self.w = np.array(d["weights"], float)
        self.faces = np.array(d["faces"], int)
        self.restq = [mquat(m[:3, :3]) for m in self.rest]
        self.axis = []
        for k in range(16):
            r, f = self.restq[k], np.array(d["fist"][k], float)
            rel = qmul(r * [-1, -1, -1, 1], f)
            if rel[3] < 0:
                rel = -rel
            n = np.linalg.norm(rel[:3])
            self.axis.append(rel[:3] / n if 2 * np.arctan2(n, rel[3]) > 0.15 else np.array([-1.0, 0, 0]))
        uniq = np.unique(np.round(self.v, 5), axis=0, return_index=True)[1]
        owner = self.w.argmax(1)
        self.palm = [i for i in uniq if owner[i] == 0]
        self.part = [[np.array([i for i in uniq if owner[i] == 1 + f * 3 + k], int) for k in range(3)] for f in range(5)]

    def skin(self, quats, idx):
        """quats: {osso: (N,4)} -> pelle (N, len(idx), 3) nello spazio della mano; ossa mancanti a riposo."""
        n = max([len(q) for q in quats.values()] or [1])
        hv = np.c_[self.v[idx], np.ones(len(idx))]
        out = np.zeros((n, len(idx), 3))
        world = {0: np.broadcast_to(np.eye(4), (n, 4, 4))}
        used = [0] + sorted({k for k in range(1, 16) if self.w[idx][:, k].max() > 0} | set(quats))
        for k in used[1:]:
            base = 1 + (k - 1) // 3 * 3
            for j in range(base, k + 1):
                if j in world:
                    continue
                loc = np.broadcast_to(np.eye(4), (n, 4, 4)).copy()
                loc[:, :3, :3] = qmat(np.broadcast_to(quats.get(j, self.restq[j][None]), (n, 4)))
                loc[:, :3, 3] = self.rest[j][:3, 3]
                world[j] = world[0 if j == base else j - 1] @ loc
        for k in used:
            wk = self.w[idx][:, k]
            if wk.max() <= 0:
                continue
            m = world[k] @ self.bind[k]
            out += wk[None, :, None] * np.einsum("nij,vj->nvi", m, hv)[..., :3]
        return out


def field(tris):
    """Distanza con segno (m, negativa dentro) su una griglia attorno alla mano."""
    axes = [np.arange(LO[k], HI[k] + STEP, STEP) for k in range(3)]
    shape = [len(a) for a in axes]
    pts = np.stack(np.meshgrid(*axes, indexing="ij"), -1).reshape(-1, 3).astype(np.float32)
    a, b, c = (tris[:, k].astype(np.float32) for k in range(3))
    keep = ((np.maximum(np.maximum(a, b), c) > LO - 0.03) & (np.minimum(np.minimum(a, b), c) < HI + 0.03)).all(1)
    best = np.full(len(pts), 0.05, np.float32) ** 2
    for i in np.nonzero(keep)[0]:
        lo = np.minimum(np.minimum(a[i], b[i]), c[i]) - 0.05
        hi = np.maximum(np.maximum(a[i], b[i]), c[i]) + 0.05
        sl = tuple(slice(*np.searchsorted(axes[k], [lo[k], hi[k]])) for k in range(3))
        p = pts.reshape(*shape, 3)[sl].reshape(-1, 3)
        if not len(p):
            continue
        ids = np.arange(len(pts)).reshape(shape)[sl].ravel()
        best[ids] = np.minimum(best[ids], tri_d2(p, a[i], b[i], c[i]))
    # Dentro = l'arma avvolge il punto (angoli solidi): regge anche facce doppie e modelli aperti.
    d = np.sqrt(best)
    near = np.nonzero(d < 0.03)[0]
    inside = np.zeros(len(pts), bool)
    for part in np.array_split(near, max(1, len(near) * len(a) // 4_000_000)):
        u, v, w = (t[None] - pts[part][:, None] for t in (a, b, c))
        lu, lv, lw = (np.sqrt((t * t).sum(-1)) for t in (u, v, w))
        top = (u * np.cross(v, w)).sum(-1)
        low = lu * lv * lw + (u * v).sum(-1) * lw + (v * w).sum(-1) * lu + (w * u).sum(-1) * lv
        inside[part] = np.abs(2 * np.arctan2(top, low).sum(1)) > 2 * np.pi
    return np.where(inside, -d, d).reshape(shape)


def tri_d2(p, a, b, c):
    ab, ac, bc = b - a, c - a, c - b
    n = np.cross(ab, ac)
    nn = n @ n
    out = np.full(len(p), np.inf, np.float32)
    for o, e in ((a, ab), (b, bc), (a, ac)):
        t = np.clip((p - o) @ e / max(e @ e, 1e-12), 0, 1)
        out = np.minimum(out, ((p - o - t[:, None] * e) ** 2).sum(1))
    if nn > 1e-16:
        q = p - a
        s = np.cross(q, ac) @ n / nn
        t = np.cross(ab, q) @ n / nn
        ok = (s >= 0) & (t >= 0) & (s + t <= 1)
        out = np.where(ok, (q @ n) ** 2 / nn, out)
    return out


def look(f, p):
    g = np.clip((p - LO) / STEP, 0, np.array(f.shape) - 1.001)
    i = g.astype(int)
    t = g - i
    out = 0
    for c in range(8):
        o = np.array([c & 1, c >> 1 & 1, c >> 2 & 1])
        out = out + np.where(o, t, 1 - t).prod(-1) * f[tuple(np.moveaxis(i + o, -1, 0))]
    return out


def finger_quats(h, f, par, clip):
    """Parametri -> rotazioni. Dita: 3 chiusure. Pollice: due inclinazioni della base e 2 chiusure, dalla clip."""
    b = 1 + f * 3
    if f < 4:
        return {b + k: qmul(h.restq[b + k][None], qaxis(h.axis[b + k], par[:, k])) for k in range(3)}
    base = qmul(np.array(clip["thumb0"], float)[None], qmul(qaxis(np.array([1.0, 0, 0]), par[:, 0]), qaxis(np.array([0, 0, 1.0]), par[:, 1])))
    return {b: base, b + 1: qmul(h.restq[b + 1][None], qaxis(h.axis[b + 1], par[:, 2])), b + 2: qmul(h.restq[b + 2][None], qaxis(h.axis[b + 2], par[:, 3]))}


def grid(f):
    if f < 4:
        ax = [np.linspace(-0.15, 1.6, 15), np.linspace(0, 1.8, 13), np.linspace(0, 1.2, 8)]
    else:
        ax = [np.linspace(-0.9, 0.9, 10), np.linspace(-0.9, 0.9, 10), np.linspace(-0.1, 0.9, 6), np.linspace(-0.1, 1.1, 6)]
    return np.stack(np.meshgrid(*ax, indexing="ij"), -1).reshape(-1, len(ax))


def score(fld, h, f, par, skins, off, trigger):
    """Costo in mm^2: affondare costa molto, restare staccati costa, le pose innaturali costano un po'."""
    mm = lambda d: d * 1000
    cost, pen_all = np.zeros(len(par)), np.zeros(len(par))
    for k in range(3):
        if skins[k].shape[1] == 0:
            continue
        d = look(fld, skins[k] + off)
        pen = mm(np.maximum(0, -d - TOUCH))
        gap = mm(np.clip(d.min(1), 0, 0.02))
        pen_all = np.maximum(pen_all, pen.max(1))
        cost += 6 * pen.max(1) ** 2 + 6 * (pen ** 2).mean(1) + [0.15, 0.6, 1.0][k] * gap ** 2
    if f < 4:
        cost += 25 * (par[:, 2] - 0.6 * par[:, 1]) ** 2 + 4 * (par[:, 0] - 0.75) ** 2
        if trigger and f == 0:
            cost += 60 * ((par[:, 0] - 0.55) ** 2 + (par[:, 1] - 0.7) ** 2)
    else:
        cost += 14 * (par[:, 0] ** 2 + par[:, 1] ** 2) + 5 * ((par[:, 2] - 0.3) ** 2 + (par[:, 3] - 0.4) ** 2)
    return cost, pen_all


def solve(job):
    wid, side, hd, tris, clip, trigger = job
    h = Hand(hd)
    fld = field(tris)
    pars, skins = [], []
    for f in range(5):
        par = grid(f)
        pars.append(par)
        q = finger_quats(h, f, par, clip)
        skins.append([h.skin(q, h.part[f][k]) for k in range(3)])
    palm = h.skin({}, h.palm)[0]
    best = None
    for dy in np.arange(-0.024, 0.0241, 0.004):
        for dz in np.arange(-0.024, 0.0241, 0.004):
            off = np.array([0, dy, dz])
            d = look(fld, palm + off)
            pen = 1000 * np.maximum(0, -d - 0.002)
            total = 6 * pen.max() ** 2 + 0.3 * (1000 * np.clip(d.min(), 0, 0.02)) ** 2 + 0.12 * ((dy * 1000) ** 2 + (dz * 1000) ** 2)
            pick = []
            for f in range(5):
                c, _ = score(fld, h, f, pars[f], skins[f], off, trigger)
                i = int(c.argmin())
                pick.append(i)
                total += c[i]
            if best is None or total < best[0]:
                best = (total, off, pick)
    _, off, pick = best
    rng = np.random.default_rng(7)
    quats, info = {}, []
    for f in range(5):
        cur = pars[f][pick[f]]
        for width in (0.12, 0.06, 0.03, 0.015):
            par = np.vstack([cur, cur + rng.normal(0, width, (400, len(cur)))])
            par[:, -2:] = np.maximum(par[:, -2:], -0.1)
            q = finger_quats(h, f, par, clip)
            c, pen = score(fld, h, f, par, [h.skin(q, h.part[f][k]) for k in range(3)], off, trigger)
            cur = par[c.argmin()]
        q = finger_quats(h, f, cur[None], clip)
        quats.update(q)
        ds = [look(fld, h.skin(q, h.part[f][k])[0] + off).min() * 1000 for k in range(3)]
        info.append("%s %s mm %.0f/%.0f/%.0f" % (NAMES[f], np.round(cur, 2).tolist(), *ds))
    palm_d = look(fld, palm + off).min() * 1000
    skin = h.skin(quats, np.arange(len(h.v)))[0] + off
    print("%s %s mano %s palmo %.0f | %s" % (wid, side, (off[1:] * 1000).round().tolist(), palm_d, " | ".join(info)), flush=True)
    return wid, side, off, {k: q[0] for k, q in quats.items()}, skin[h.faces]


def main():
    data = json.load(open(sys.argv[1]))
    only = sys.argv[3].split(",") if len(sys.argv) > 3 else list(data["weapons"])
    table = {}
    with ProcessPoolExecutor() as pool:
        right = {}
        for side in ("r", "l"):
            jobs = []
            for wid in only:
                row = data["weapons"][wid]
                if side not in row["hand"]:
                    continue
                hand = m34(row["hand"][side])
                tris = np.array(row["tris"], float).reshape(-1, 3)
                if side == "l" and wid in right and row["wrap"]:      # la sinistra chiude anche sopra la destra
                    tris = np.vstack([tris, right[wid]])
                inv = np.linalg.inv(hand)
                tris = (tris @ inv[:3, :3].T + inv[:3, 3]).reshape(-1, 3, 3)
                gun = row["fam"] in ("pistol", "smg", "rifle", "hip")
                jobs.append((wid, side, data["hands"][side], tris, row["clip"][side], gun and side == "r"))
            for wid, _, off, quats, faces in pool.map(solve, jobs):
                table.setdefault(wid, {})[side] = (off, quats)
                if side == "r":
                    hand = m34(data["weapons"][wid]["hand"]["r"])
                    right[wid] = faces.reshape(-1, 3) @ hand[:3, :3].T + hand[:3, 3]
    with open(sys.argv[2], "w", encoding="utf-8", newline="\n") as out:
        out.write("extends RefCounted\n## Presa di ogni arma in prima persona. File generato da tools/finger_grips (export.gd, poi solve.py): non modificarlo a mano.\n"
                  "## arma -> lato -> [spostamento della mano (m, spazio della mano), 15 rotazioni xyzw: indice, medio, anulare, mignolo, pollice,\n"
                  "## e per le armi bianche la direzione delle nocche rispetto all'arma: la mano non gira attorno al manico]\n"
                  "const DATA := {\n")
        for wid in sorted(table):
            out.write('\t"%s": {\n' % wid)
            for side, (off, quats) in table[wid].items():
                vals = ", ".join("%.4f" % v for k in range(1, 16) for v in quats[k])
                way = data["weapons"][wid]["f"].get(side)
                tail = ", Vector3(%.4f, %.4f, %.4f)" % tuple(way) if way else ""
                out.write('\t\t"%s": [Vector3(%.4f, %.4f, %.4f), [%s]%s],\n' % (side, *off, vals, tail))
            out.write("\t},\n")
        out.write("}\n")


if __name__ == "__main__":
    main()
