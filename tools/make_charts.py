"""Draw the README charts from the saved results.

Every number comes from a file in results/ or from the compatibility matrix,
so `make charts` redraws them after a new run. Output: docs/charts/*.svg.
No extra packages: the SVG is written by hand.
"""
import json
import os
import re
from html import escape

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "docs", "charts")

# Colors by role, light and dark. Categorical slots 1-4 and the status steps
# come from a palette checked for colour-blind separation.
COLORS = {
    "c1": ("#257de0", "#338ced"),   # blue
    "c2": ("#f47230", "#e76624"),   # orange
    "c3": ("#00b894", "#00a888"),   # aqua
    "c4": ("#f2a600", "#d28e05"),   # yellow
    "good": ("#0aac23", "#0aac23"),
    "warning": ("#fbb315", "#fbb315"),
    "serious": ("#f18a59", "#f18a59"),
    "critical": ("#dc3c3d", "#dc3c3d"),
    "muted": ("#c2c2c2", "#474747"),
}
DARK_TEXT_ON = {"c4", "warning", "muted"}   # fills that need dark label text

W = 760
LABEL_W = 250
BAR_W = 420
BAR_H = 22
ROW_GAP = 12
GAP = 2          # surface gap between segments
RADIUS = 4       # rounded data end


def load(path):
    with open(os.path.join(ROOT, path)) as f:
        return json.load(f)


def results(path):
    return load(path)["results"]


def style():
    light = "\n".join(f"  .{k} {{ fill: {v[0]}; }}" for k, v in COLORS.items())
    dark = "\n".join(f"    .{k} {{ fill: {v[1]}; }}" for k, v in COLORS.items())
    return f"""<style>
  text {{ font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif; }}
  .title {{ font-size: 16px; font-weight: 600; fill: #191919; }}
  .sub, .axis, .legend, .total {{ font-size: 12px; fill: #666666; }}
  .label {{ font-size: 13px; fill: #191919; }}
  .group {{ font-size: 12px; font-weight: 600; fill: #191919; letter-spacing: 0.04em; }}
  .in {{ font-size: 12px; font-weight: 600; fill: #ffffff; }}
  .in.dark {{ fill: #0b0b0b; }}
  .base {{ stroke: #c2c2c2; stroke-width: 1; }}
{light}
  @media (prefers-color-scheme: dark) {{
    .title, .label, .group {{ fill: #efefef; }}
    .sub, .axis, .legend, .total {{ fill: #9c9c9c; }}
    .in.dark {{ fill: #0b0b0b; }}
    .base {{ stroke: #474747; }}
{dark}
  }}
</style>"""


def seg_path(x, y, w, h, round_end):
    """A segment; the last one gets a rounded right (data) end."""
    if not round_end or w <= 0:
        return f'<rect x="{x:.1f}" y="{y}" width="{max(w, 0):.1f}" height="{h}"/>'
    r = min(RADIUS, w / 2, h / 2)
    return (f'<path d="M{x:.1f},{y} H{x + w - r:.1f} A{r},{r} 0 0 1 {x + w:.1f},{y + r} '
            f'V{y + h - r} A{r},{r} 0 0 1 {x + w - r:.1f},{y + h} H{x:.1f} Z"/>')


def chart(name, title, subtitle, legend, groups, scale_max, note=None):
    """groups: [(group_title or None, [(row_label, [(series_key, value)], total_text)])]
    legend: [(series_key, color_class, legend_text)]"""
    color_of = {k: c for k, c, _ in legend}
    text_of = {k: t for k, _, t in legend}
    parts = []
    y = 28
    parts.append(f'<text class="title" x="0" y="{y}">{escape(title)}</text>')
    y += 20
    parts.append(f'<text class="sub" x="0" y="{y}">{escape(subtitle)}</text>')
    y += 24
    # legend, one row
    x = 0
    for key, cls, text in legend:
        parts.append(f'<rect class="{cls}" x="{x}" y="{y - 10}" width="10" height="10" rx="2"/>')
        parts.append(f'<text class="legend" x="{x + 15}" y="{y}">{escape(text)}</text>')
        x += 15 + 6.5 * len(text) + 20
    y += 18
    unit = BAR_W / scale_max
    rows_desc = []
    for gtitle, rows in groups:
        if gtitle:
            y += 14 if y < 100 else 34
            parts.append(f'<text class="group" x="0" y="{y}">{escape(gtitle.upper())}</text>')
            y += 8
        for label, segs, total in rows:
            y += ROW_GAP
            parts.append(f'<text class="label" x="0" y="{y + 15}">{escape(label)}</text>')
            x = LABEL_W
            shown = [(k, v) for k, v in segs if v > 0]
            for i, (key, value) in enumerate(shown):
                w = value * unit - (GAP if i < len(shown) - 1 else 0)
                cls = color_of[key]
                tip = f"{label}: {value} {text_of[key]}"
                parts.append(f'<g class="{cls}"><title>{escape(tip)}</title>'
                             f'{seg_path(x, y, w, BAR_H, i == len(shown) - 1)}</g>')
                txt = str(value)
                if w >= 8 * len(txt) + 10:
                    dark = " dark" if cls in DARK_TEXT_ON else ""
                    parts.append(f'<text class="in{dark}" x="{x + 6:.1f}" y="{y + 15}">{txt}</text>')
                x += value * unit
            parts.append(f'<line class="base" x1="{LABEL_W}" y1="{y - 3}" x2="{LABEL_W}" y2="{y + BAR_H + 3}"/>')
            parts.append(f'<text class="total" x="{x + 8:.1f}" y="{y + 15}">{escape(total)}</text>')
            rows_desc.append(f"{label}: " + ", ".join(f"{v} {text_of[k]}" for k, v in segs) + f" ({total})")
            y += BAR_H
    if note:
        y += 26
        parts.append(f'<text class="sub" x="0" y="{y}">{escape(note)}</text>')
    h = y + 14
    desc = escape(subtitle + ". " + "; ".join(rows_desc))
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{h}" viewBox="0 0 {W} {h}" '
           f'role="img" aria-labelledby="t d">\n<title id="t">{escape(title)}</title>\n'
           f'<desc id="d">{desc}</desc>\n{style()}\n' + "\n".join(parts) + "\n</svg>\n")
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, name), "w") as f:
        f.write(svg)
    print(f"docs/charts/{name}")


def ok_count(rows):
    return sum(1 for r in rows if r.get("ok") and not r.get("skipped"))


# ---------- 1. Before and after: statements that load ----------
def chart_load():
    groups = []
    for gname, base, mig in [("LMS", "results/probes/baseline_unchanged.json", "results/probes/migrated_11.8.json"),
                             ("HR", "results/probes/baseline_hr_unchanged.json", "results/probes/migrated_hr_11.8.json")]:
        rows = []
        for label, path in [("Oracle code, unchanged", base), ("Migrated code", mig)]:
            r = results(path)
            good = ok_count(r)
            rows.append((label, [("ok", good), ("fail", len(r) - good)], f"{good} of {len(r)}"))
        groups.append((gname, rows))
    chart("load.svg", "Statements that load on MariaDB 11.8",
          "Before: the Oracle files as they are, plain sql_mode=ORACLE. After: corpus/mariadb/",
          [("ok", "good", "runs"), ("fail", "critical", "error")], groups,
          max(len(results(p)) for p in ["results/probes/migrated_11.8.json", "results/probes/baseline_unchanged.json",
                                         "results/probes/baseline_hr_unchanged.json", "results/probes/migrated_hr_11.8.json"]),
          note="Most errors before migration are knock-on errors of one cause each: the LOANS table (LMS), named inline NOT NULL (HR).")


# ---------- 2. What happened to each schema object ----------
def matrix_buckets():
    """Counts from the headline tables of docs/COMPATIBILITY_MATRIX.md."""
    text = open(os.path.join(ROOT, "docs", "COMPATIBILITY_MATRIX.md")).read()
    lms, hr = text.split("## HR sample schema", 1)
    out = []
    for part in (lms, hr):
        nums = []
        for pat in (r"\*\*1\. Runs unchanged\*\* \| \*\*(\d+)\*\*",
                    r"\*\*2\. Runs after a change\*\* \| \*\*(\d+)\*\*",
                    r"\*\*3\. No equivalent\*\* \| \*\*(\d+)"):
            nums.append(int(re.search(pat, part).group(1)))
        out.append(nums)
    return out


def chart_objects():
    (l1, l2, l3), (h1, h2, h3) = matrix_buckets()
    groups = [(None, [
        ("LMS (library system)", [("same", l1), ("changed", l2), ("none", l3)], f"{l1 + l2 + l3} objects"),
        ("HR (Oracle sample schema)", [("same", h1), ("changed", h2), ("none", h3)], f"{h1 + h2 + h3} objects"),
    ])]
    chart("objects.svg", "What happened to each schema object",
          "Tables, indexes, sequences, views, functions, procedures and triggers",
          [("same", "c1", "runs unchanged"), ("changed", "c2", "runs after a change"), ("none", "c3", "no equivalent")],
          groups, max(l1 + l2 + l3, h1 + h2 + h3),
          note="HR's one object with no equivalent: the SECURE_EMPLOYEES trigger, which Oracle installs disabled.")


# ---------- 3. Verification cases per setup ----------
def chart_cases():
    groups = []
    for gname, pre in [("LMS", "results_"), ("HR", "results_hr_")]:
        rows = []
        for label, path in [("MariaDB 11.8, only sql_mode=ORACLE", f"results/verify/{pre}naive_11.8.json"),
                            ("MariaDB 11.8, recommended settings", f"results/verify/{pre}recommended_11.8.json"),
                            ("MariaDB 13.0, recommended settings", f"results/verify/{pre}recommended_13.0.json"),
                            ("Oracle Database Free", f"results/oracle/cases_{gname.lower()}.json")]:
            r = results(path)
            good = ok_count(r)
            skipped = sum(1 for c in r if c.get("skipped"))
            wrong = len(r) - good - skipped
            rows.append((label, [("pass", good), ("wrong", wrong), ("skip", skipped)], f"{good}/{len(r) - skipped}"))
        groups.append((gname, rows))
    chart("cases.svg", "Verification cases that pass",
          "The same case files on every engine. A failure here is a wrong answer, not an error",
          [("pass", "good", "same answer as Oracle"), ("wrong", "critical", "wrong answer, no error"),
           ("skip", "muted", "MariaDB-only, skipped on Oracle")],
          groups, 62)


# ---------- 4. Which setting fixes each silent wrong answer ----------
SETTING_RULES = [
    ("div", re.compile(r"division", re.I)),
    ("strict", re.compile(r"commission|ORA-01438", re.I)),
    ("esin", re.compile(r"empty|''", re.I)),
    ("coll", re.compile(r"case|lowercase|trailing", re.I)),
]


def chart_silent():
    groups = []
    rows = []
    for gname, path in [("LMS", "results/verify/results_naive_11.8.json"),
                        ("HR", "results/verify/results_hr_naive_11.8.json")]:
        counts = {k: 0 for k, _ in SETTING_RULES}
        failed = [c for c in results(path) if not c.get("ok")]
        for c in failed:
            key = next(k for k, rx in SETTING_RULES if rx.search(c["case"]))
            counts[key] += 1
        segs = [(k, counts[k]) for k in ("coll", "esin", "strict", "div")]
        rows.append((gname, segs, f"{len(failed)} wrong answers"))
    groups.append((None, rows))
    chart("silent.svg", "Silent wrong answers with only sql_mode=ORACLE, by the setting that fixes them",
          "All of them disappear with config/mariadb-oracle.cnf",
          [("coll", "c1", "collation utf8mb4_nopad_bin"), ("esin", "c2", "EMPTY_STRING_IS_NULL"),
           ("strict", "c3", "STRICT_TRANS_TABLES"), ("div", "c4", "ERROR_FOR_DIVISION_BY_ZERO")],
          groups, 8)


# ---------- 5. Oracle features on MariaDB 11.8 and 13.0 ----------
def feature_rows():
    text = open(os.path.join(ROOT, "docs", "COMPATIBILITY_MATRIX.md")).read()
    sec = text.split("## Feature matrix", 1)[1].split("\n## ", 1)[0]
    rows = []
    for line in sec.splitlines():
        if not line.startswith("| ") or line.startswith("| Feature"):
            continue
        line = re.sub(r"`[^`]*`", "x", line)          # code may contain |
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        rows.append((cells[1], cells[2]))
    return rows


def classify(cell):
    if cell.startswith("Works") and ("/" in cell or "(" in cell):
        return "limits"
    return {"Works": "works", "Differs": "differs", "Error": "error"}[cell.split()[0]]


def chart_features():
    rows = feature_rows()
    out = []
    for i, ver in enumerate(["11.8", "13.0"]):
        counts = {"works": 0, "limits": 0, "differs": 0, "error": 0}
        for r in rows:
            counts[classify(r[i])] += 1
        out.append((f"MariaDB {ver}", [(k, counts[k]) for k in ("works", "limits", "differs", "error")],
                    f"{len(rows)} features"))
    chart("features.svg", "Oracle features under sql_mode=ORACLE",
          "One row per feature in the compatibility matrix, each backed by a probe",
          [("works", "good", "works as on Oracle"), ("limits", "warning", "works, with limits"),
           ("differs", "critical", "runs, different result"), ("error", "serious", "rejected")],
          [(None, out)], len(rows),
          note="13.0 adds TRUNC(date), TO_DATE, (+) joins and multi-event triggers. The silent differences stay the same.")


if __name__ == "__main__":
    chart_load()
    chart_objects()
    chart_cases()
    chart_silent()
    chart_features()
