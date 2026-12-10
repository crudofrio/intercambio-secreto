#!/usr/bin/env python3
"""Prueba el lector del documento con la misma forma que el export real."""

import sys
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from sync_deseos import ZIP_URL, assemble, download_zip, fold_name, parse_html  # noqa: E402

FIXTURE = Path(__file__).resolve().parent / "fixtures" / "deseos.html"


class ParserTests(unittest.TestCase):
    def test_fixture_matches_the_doc_shape(self) -> None:
        people = {person["slug"]: person for person in assemble(parse_html(FIXTURE.read_text(encoding="utf-8")))}
        self.assertEqual(fold_name("Angela "), "angela")
        self.assertEqual(fold_name("José "), "jose")
        self.assertNotIn("angela", people)
        self.assertEqual(people["agatica"]["items"], [])
        texts = [item["text"] for item in people["delfina"]["items"] if item["type"] == "text"]
        images = [item["src"] for item in people["delfina"]["items"] if item["type"] == "image"]
        self.assertEqual(texts, [
            "Matcha de ig: @matcha_mood",
            "Camiseta blanca de gala talla S, su tienda es en urdesa",
            "Vela navideña con olor rico",
        ])
        self.assertEqual(images, ["images/image2.jpg", "images/image1.png"])
        self.assertEqual(
            [item["type"] for item in people["samira"]["items"]],
            ["image"],
        )
        for slug in ("jordana", "alejandro", "jose", "milu", "daniela", "leonardo"):
            self.assertEqual(people[slug]["items"], [], slug)
        self.assertEqual(
            [person["slug"] for person in assemble(parse_html(FIXTURE.read_text(encoding="utf-8")))],
            ["delfina", "jordana", "milu", "agatica", "samira", "jose", "leonardo", "alejandro", "daniela"],
        )


@unittest.skipUnless(__import__("os").environ.get("LIVE_DESEOS") == "1", "solo contra el export real")
class LiveExportTests(unittest.TestCase):
    def test_real_doc_export(self) -> None:
        blob = download_zip()
        self.assertTrue(blob.startswith(b"PK"))
        with zipfile.ZipFile(__import__("io").BytesIO(blob)) as archive:
            html_name = next(name for name in archive.namelist() if name.lower().endswith(".html"))
            html_text = archive.read(html_name).decode("utf-8")
            image_names = [name for name in archive.namelist() if "/image" in name.lower() or name.lower().startswith("images/")]
        people = {person["slug"]: person for person in assemble(parse_html(html_text))}
        self.assertNotIn("angela", people)
        self.assertIn("agatica", people)
        for slug in ("delfina", "jordana", "milu", "samira", "jose", "leonardo", "alejandro", "daniela"):
            self.assertIn(slug, people)
        delfina_text = " ".join(item.get("text", "") for item in people["delfina"]["items"])
        self.assertIn("Matcha", delfina_text)
        self.assertIn("urdesa", delfina_text.lower())
        self.assertTrue(any(item["type"] == "image" for item in people["delfina"]["items"]))
        self.assertTrue(any(item["type"] == "image" for item in people["samira"]["items"]))
        self.assertGreaterEqual(len(image_names), 2)
        self.assertIn(ZIP_URL.split("/export")[0], "https://docs.google.com/document/d/1MLtXjnbyZe2yH5vlK07FbvEsDxfCh_FN7Kc-5kkm5h0")


if __name__ == "__main__":
    unittest.main()
