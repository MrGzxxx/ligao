#!/usr/bin/env python3
"""按 git 提交日期刷新 sitemap.xml 的 lastmod（发布前自动调用）。

用法：python3 deploy/make_sitemap.py [--dry-run]
规则：每个 <loc> 对应的源文件取 `git log -1 --format=%cs`，没有提交记录时退回文件 mtime。
新增页面若已在 sitemap 里则更新，未在 sitemap 里的页面会打印提示（不自动加，需要人工定优先级）。
"""
import datetime
import pathlib
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parent.parent
SITEMAP = ROOT / "sitemap.xml"
NS = "http://www.sitemaps.org/schemas/sitemap/0.9"
ET.register_namespace("", NS)
DRY = "--dry-run" in sys.argv


def file_of(url: str) -> pathlib.Path:
    rel = url.replace("https://ligaomenye.com/", "")
    if rel == "" or rel.endswith("/"):
        return ROOT / (rel + "index.html")
    return ROOT / rel


def git_date(p: pathlib.Path) -> str:
    try:
        out = subprocess.run(
            ["git", "log", "-1", "--format=%cs", "--", str(p.relative_to(ROOT))],
            cwd=ROOT, capture_output=True, text=True, timeout=30).stdout.strip()
    except Exception:  # noqa: BLE001
        out = ""
    return out or datetime.date.fromtimestamp(p.stat().st_mtime).isoformat()


def main() -> int:
    tree = ET.parse(SITEMAP)
    root = tree.getroot()
    changed = missing = 0
    listed: set[pathlib.Path] = set()
    for u in root.findall(f"{{{NS}}}url"):
        loc_el = u.find(f"{{{NS}}}loc")
        if loc_el is None or not loc_el.text:
            continue
        loc = loc_el.text.strip()
        f = file_of(loc)
        if not f.exists():
            print(f"  ! sitemap 里的地址找不到源文件: {loc} -> {f.relative_to(ROOT)}")
            missing += 1
            continue
        listed.add(f)
        d = git_date(f)
        lm = u.find(f"{{{NS}}}lastmod")
        if lm is None:
            lm = ET.SubElement(u, f"{{{NS}}}lastmod")
        if lm.text != d:
            lm.text = d
            changed += 1

    if not DRY:
        tree.write(SITEMAP, encoding="UTF-8", xml_declaration=True)
        txt = SITEMAP.read_text(encoding="utf-8")
        txt = re.sub(r"<url>\s*<loc>", "<url>\n    <loc>", txt)
        txt = re.sub(r"</loc>\s*<lastmod>", "</loc>\n    <lastmod>", txt)
        txt = re.sub(r"</lastmod>\s*<changefreq>", "</lastmod>\n    <changefreq>", txt)
        txt = re.sub(r"</changefreq>\s*<priority>", "</changefreq>\n    <priority>", txt)
        txt = re.sub(r"</priority>\s*</url>", "</priority>\n  </url>", txt)
        SITEMAP.write_text(txt, encoding="utf-8")

    print(f"sitemap: {len(root.findall(f'{{{NS}}}url'))} 条，lastmod 更新 {changed} 条"
          + ("，缺失源文件 " + str(missing) + " 条" if missing else "")
          + (" [dry-run]" if DRY else ""))

    # 提示未收录的页面
    pages = [p for p in ROOT.rglob("*.html")
             if ".git" not in p.parts and not set(p.relative_to(ROOT).parts[:1]) & {"deploy", "tools"}]
    extra = [p for p in pages if p not in listed]
    if extra:
        print("  未写入 sitemap 的页面（确认是否该收录）:")
        for p in extra:
            print("   -", p.relative_to(ROOT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
