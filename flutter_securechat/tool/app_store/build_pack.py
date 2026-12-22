"""Rebuild the offline index, printable guide and checked release bundle."""
from pathlib import Path
from html.parser import HTMLParser
from urllib.parse import urlparse
import hashlib
import json
import re
import struct
import subprocess
import tempfile
import zipfile
import zlib

TOOL = Path(__file__).resolve().parent
PROJECT = TOOL.parents[1]
PACK = PROJECT / "app_store"
ART = PACK / "02_Gorseller"
COPY = PACK / "01_Metinler"
GUIDE = PACK / "00_Yayin_Rehberi.pdf"
META = json.loads((COPY / "metadata.json").read_text(encoding="utf-8"))
SIZES = [(1206, 2622), (1320, 2868)]
NAMES = ["chats", "pin", "calls", "poll", "files", "timer", "event", "notes"]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def verify_png(path, size):
    data = path.read_bytes()
    require(data.startswith(b"\x89PNG\r\n\x1a\n"), path)
    offset = 8
    types = []
    while offset < len(data):
        length, key = struct.unpack_from(">I4s", data, offset)
        end = offset + length + 8
        crc, = struct.unpack_from(">I", data, end)
        require(zlib.crc32(data[offset + 4:end]) == crc, path)
        types.append(key)
        offset = end + 4
    require(types[0] == b'IHDR' and types[-1] == b'IEND', path)
    require(b'IDAT' in types and b'tRNS' not in types and b'acTL' not in types, path)
    require(struct.unpack_from(">IIBB", data, 16) == (*size, 8, 2), path)


def verify_assets():
    require(set(META) == {"tr-TR", "en-US", "de-DE", "ar-SA"}, "locales")
    paths = set()
    for locale, item in META.items():
        fields = item["fields"]
        for key, text in fields.items():
            raw = (COPY / locale / (key + ".txt")).read_text(encoding="utf-8")
            require(raw.strip() == text and text.strip(), (locale, key))
        for key, limit in dict(name=30, subtitle=30, promotional_text=170, description=4000).items():
            require(len(fields[key]) <= limit, (locale, key))
        keywords = fields["keywords"]
        require(len(keywords.encode()) <= 100, locale)
        require(all(len(k.strip()) > 2 for k in keywords.split(",")), locale)
        for width, height in SIZES:
            folder = ART / item["screenshots"] / f"{width}x{height}"
            for index, name in enumerate(NAMES, 1):
                path = folder / f"{index:02d}_{name}.png"
                verify_png(path, (width, height))
                paths.add(path)
    require(len(paths) == 64, "screen count")
    require(len({digest(f) for f in paths}) == 64, "duplicate screenshot")
    icon = ART / "ELCIM-1024.png"
    verify_png(icon, (1024, 1024))
    source = PROJECT / "ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png"
    require(digest(icon) == digest(source), "icon mismatch")
    require(paths | {icon} == set(ART.rglob("*.png")), "unexpected screenshot")
    print("64 RGB screenshots, source icon and 4 localized metadata sets verified")


def create_index():
    template = (TOOL / "panel.html").read_text(encoding="utf-8")
    payload = json.dumps(META, ensure_ascii=False).replace("</", "<\\/")
    (PACK / "index.html").write_text(template.replace("/*APP_STORE_METADATA*/", payload), encoding="utf-8")


def create_guide():
    template = (TOOL / "guide.html").read_text(encoding="utf-8")
    pages = []
    for page, data in enumerate(META.values(), 4):
        code = data["screenshots"]
        frames = ''.join(f'<img src="02_Gorseller/{code}/1206x2622/0{i}_{key}.png" alt="{key}">'
                         for i, key in enumerate(NAMES, 1))
        pages.append(f'''<section><div class="top">ELÇİM　/　GÖRSEL DİZİNİ <b>0{page}　/　07</b></div>
        <h2>{data["language"]}</h2><p class="path">02_Gorseller/{code}　 ·　1206 × 2622　 /　1320 × 2868</p>
        <div class="grid">{frames}</div></section>''')
    content = template.replace("<!--gallery-->", ''.join(pages))
    with tempfile.TemporaryDirectory() as temp:
        html = Path(temp) / "print.html"
        html.write_text(content, encoding="utf-8")
        subprocess.run(["weasyprint", "--base-url", PACK.as_uri() + "/", "--dpi", "145",
                        str(html), str(GUIDE)], check=True)
    info = subprocess.check_output(["pdfinfo", str(GUIDE)], text=True)
    require(re.search(r'Pages:\s+7\b', info), "PDF layout")


class Links(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.path = path

    def handle_starttag(self, tag, attrs):
        for key, value in attrs:
            if key not in ("href", "src") or not value:
                continue
            url = urlparse(value)
            if url.scheme in ("https", "mailto") or not url.path:
                continue
            target = (self.path.parent / url.path).resolve()
            require(target.is_relative_to(PACK) and target.is_file(), (self.path, value))


def verify_links():
    # Policy drafts need owner approval. Only the support pages and shared
    # assets are expected to match the deployment sources byte for byte.
    site = PROJECT / "server_hardened/deploy/site"
    shared = ["style.css", "help.css", "logo.png", "logo-32.png"]
    for data in META.values():
        path = urlparse(data["fields"]["support_url"]).path.lstrip("/")
        shared.append(path + ".html")
    for name in shared:
        require((site / name).read_bytes() == (PACK / "05_Web/site" / name).read_bytes(),
                f"Website and store pack differ: {name}")
    for path in PACK.rglob("*.html"):
        Links(path).feed(path.read_text(encoding="utf-8"))
    for path in PACK.rglob("*.md"):
        for target in re.findall(r'\]\(([^)]+)\)', path.read_text(encoding="utf-8")):
            if not urlparse(target).scheme:
                require((path.parent / target).is_file(), (path, target))
    for locale, data in META.items():
        language = locale.split("-")[0]
        prefix = "/" if language == "tr" else f"/{language}/"
        for key in ["support_url", "privacy_url"]:
            url = urlparse(data["fields"][key])
            require(url.scheme == "https" and url.netloc == "elcim.com.tr", key)
            require(url.path == prefix + key.removesuffix("_url"), (locale, key, url.path))
            require((PACK / "05_Web/site" / (url.path.lstrip("/") + ".html")).is_file(), key)
    print("Local website and document references verified")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def bundle():
    manifest = PACK / "06_Kontroller/SHA256SUMS"
    files = sorted(p for p in PACK.rglob("*") if p.is_file() and p != manifest)
    for path in files:
        require(path.suffix in {".txt", ".json", ".png", ".pdf", ".html", ".md", ".css", ".csv"}, path)
        require(not path.is_symlink() and path.resolve().is_relative_to(PACK), path)
    manifest.write_text(''.join(f"{digest(p)}  {p.relative_to(PACK)}\n" for p in files))
    archive = PROJECT / "ELCIM-App-Store-1.0.80.zip"
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as out:
        for path in [*files, manifest]:
            out.write(path, "ELCIM-App-Store/" + str(path.relative_to(PACK)))
    with zipfile.ZipFile(archive) as check:
        require(check.testzip() is None, archive)
    print(archive, archive.stat().st_size, digest(archive))


if __name__ == "__main__":
    verify_assets()
    create_index()
    create_guide()
    verify_links()
    bundle()
