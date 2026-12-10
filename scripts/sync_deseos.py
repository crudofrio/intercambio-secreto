#!/usr/bin/env python3
"""Baja el Google Doc de deseos y lo deja como JSON e imágenes estáticas.

El documento tiene que estar compartido con «quien tenga el enlace».
No escribe nada en el doc. La app solo lee el resultado.

Para cambiar el nombre del doc que corresponde a alguien de la app,
edita DOC_NAME_TO_SLUG. Hoy «Angela» en el doc es Agatica en la app.
"""

from __future__ import annotations

import html
import io
import json
import re
import sys
import zipfile
from datetime import datetime, timezone
from html.parser import HTMLParser
from pathlib import Path
from urllib.request import urlopen

DOC_ID = "1MLtXjnbyZe2yH5vlK07FbvEsDxfCh_FN7Kc-5kkm5h0"
DOC_URL = f"https://docs.google.com/document/d/{DOC_ID}/edit"
ZIP_URL = f"https://docs.google.com/document/d/{DOC_ID}/export?format=zip"

# Nombre en el doc, ya normalizado (minúsculas, sin tildes) -> slug de la app.
DOC_NAME_TO_SLUG = {
    "jordana": "jordana",
    "angela": "agatica",
    "agatica": "agatica",
    "delfina": "delfina",
    "alejandro": "alejandro",
    "jose": "jose",
    "samira": "samira",
    "milu": "milu",
    "daniela": "daniela",
    "leonardo": "leonardo",
}

PEOPLE = [
    ("delfina", "Delfina"),
    ("jordana", "Jordana"),
    ("milu", "Milu"),
    ("agatica", "Agatica"),
    ("samira", "Samira"),
    ("jose", "José"),
    ("leonardo", "Leonardo"),
    ("alejandro", "Alejandro"),
    ("daniela", "Daniela"),
]

HEADING_TAGS = {"p", "h1", "h2", "h3", "h4", "h5", "h6"}


def fold_name(value: str) -> str:
    text = html.unescape(value or "")
    text = text.replace("\xa0", " ").strip().lower()
    text = text.translate(str.maketrans(
        "áéíóúüñàèìòùäëïöâêîôû",
        "aeiouunaeiouaeioaeiou",
    ))
    return re.sub(r"\s+", " ", text)


def clean_text(value: str) -> str:
    text = html.unescape(value or "")
    text = text.replace("\xa0", " ")
    return re.sub(r"\s+", " ", text).strip()


class DocParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.parts: list[tuple[str, str]] = []
        self._skip = 0
        self._tag: str | None = None
        self._buf: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag in {"style", "script"}:
            self._skip += 1
            return
        if self._skip:
            return
        if tag in HEADING_TAGS or tag == "li":
            self._tag = tag
            self._buf = []
        if tag == "img":
            src = dict(attrs).get("src") or ""
            src = src.split("?", 1)[0].strip()
            if src:
                self.parts.append(("img", src))

    def handle_endtag(self, tag: str) -> None:
        if tag in {"style", "script"} and self._skip:
            self._skip -= 1
            return
        if self._skip:
            return
        if tag == self._tag:
            self.parts.append((tag, clean_text("".join(self._buf))))
            self._tag = None
            self._buf = []

    def handle_data(self, data: str) -> None:
        if self._skip or self._tag is None:
            return
        self._buf.append(data)


def parse_html(raw: str) -> list[dict]:
    parser = DocParser()
    parser.feed(raw)
    sections: list[dict] = []
    current: dict | None = None
    for kind, value in parser.parts:
        if kind in HEADING_TAGS and fold_name(value) in DOC_NAME_TO_SLUG:
            current = {"doc_name": clean_text(value), "items": []}
            sections.append(current)
            continue
        if current is None or not value:
            continue
        if kind == "img":
            current["items"].append({"type": "image", "src": value})
        elif kind in HEADING_TAGS or kind == "li":
            current["items"].append({"type": "text", "text": value})
    return sections


def assemble(sections: list[dict]) -> list[dict]:
    grouped: dict[str, dict] = {}
    extras: list[dict] = []
    for section in sections:
        slug = DOC_NAME_TO_SLUG.get(fold_name(section["doc_name"]))
        if not slug:
            extras.append(section)
            continue
        bucket = grouped.setdefault(slug, {"doc_name": section["doc_name"], "items": []})
        bucket["items"].extend(section["items"])
    people = []
    for slug, name in PEOPLE:
        data = grouped.get(slug, {"doc_name": name, "items": []})
        people.append({
            "slug": slug,
            "name": name,
            "doc_name": data["doc_name"],
            "items": list(data["items"]),
        })
    for extra in extras:
        people.append({
            "slug": None,
            "name": extra["doc_name"],
            "doc_name": extra["doc_name"],
            "items": list(extra["items"]),
        })
    return people


def _read_zip(blob: bytes) -> tuple[str, dict[str, bytes]]:
    with zipfile.ZipFile(io.BytesIO(blob)) as archive:
        html_name = next((name for name in archive.namelist() if name.lower().endswith(".html")), None)
        if not html_name:
            raise RuntimeError("El zip del documento no trae HTML")
        html_text = archive.read(html_name).decode("utf-8", errors="replace")
        images = {
            name: archive.read(name)
            for name in archive.namelist()
            if name.lower().endswith((".png", ".jpg", ".jpeg", ".gif", ".webp"))
        }
    return html_text, images


def _save_image(blob: bytes, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    try:
        from PIL import Image
    except ImportError:
        dest.write_bytes(blob)
        return
    with Image.open(io.BytesIO(blob)) as image:
        image = image.convert("RGB")
        image.thumbnail((1100, 1600), Image.Resampling.LANCZOS)
        image.save(dest, "JPEG", quality=80, optimize=True)


def write_site(root: Path, people: list[dict], images: dict[str, bytes], updated_at: str) -> None:
    out_dir = root / "deseos"
    img_dir = out_dir / "img"
    if out_dir.exists():
        for old in img_dir.glob("*"):
            old.unlink()
    img_dir.mkdir(parents=True, exist_ok=True)
    for person in people:
        slug = person["slug"] or "otro"
        count = 0
        rewritten = []
        for item in person["items"]:
            if item["type"] != "image":
                rewritten.append(item)
                continue
            blob = images.get(item["src"])
            if blob is None:
                continue
            count += 1
            filename = f"{slug}-{count}.jpg"
            _save_image(blob, img_dir / filename)
            rewritten.append({
                "type": "image",
                "src": f"deseos/img/{filename}",
                "alt": f"Deseo de {person['name']}",
            })
        person["items"] = rewritten
    payload = {
        "updated_at": updated_at,
        "doc_url": DOC_URL,
        "people": people,
    }
    (out_dir / "deseos.json").write_text(
        json.dumps(payload, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )


def download_zip() -> bytes:
    with urlopen(ZIP_URL, timeout=60) as response:
        blob = response.read()
    if not blob.startswith(b"PK"):
        raise RuntimeError("Google no devolvió el zip del documento. Revisa que el enlace siga público.")
    return blob


def main() -> None:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else "public")
    html_text, images = _read_zip(download_zip())
    sections = parse_html(html_text)
    if not sections:
        raise SystemExit("No encontramos los nombres en el documento.")
    people = assemble(sections)
    updated_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    write_site(root, people, images, updated_at)
    filled = sum(1 for person in people if person["items"])
    print(f"Deseos listos: {filled} personas con contenido, actualización {updated_at}")


if __name__ == "__main__":
    main()
