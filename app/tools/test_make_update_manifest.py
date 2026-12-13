"""Testes do gerador do manifesto (spec 0005, A8). Rodar: python3 -m unittest discover app/tools"""
import datetime
import hashlib
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_update_manifest as m  # noqa: E402

PUBSPEC = "name: playvs\nversion: 0.2.0+7\n"
NOTES = """# Notas

## 0.2.0 – 20/12/2026
- Novidade
  que continua
- Outra

## 0.1.0 – 13/12/2026
- Primeira

## 0.3.0 – futura
- Ainda não saiu
"""
URL = "https://github.com/fabianoheringer/playvs-releases/releases/download/v0.2.0/playvs-windows-0.2.0.zip"
SETUP_URL = "https://github.com/fabianoheringer/playvs-releases/releases/download/v0.2.0/playvs-setup-0.2.0.exe"


class ManifestTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.zip = os.path.join(self.tmp.name, "p.zip")
        with open(self.zip, "wb") as f:
            f.write(b"PK conteudo de teste")
        self.setup = os.path.join(self.tmp.name, "s.exe")
        with open(self.setup, "wb") as f:
            f.write(b"MZ instalador")

    def tearDown(self):
        self.tmp.cleanup()

    def test_manifesto_certo(self):
        man, body = m.build("v0.2.0", PUBSPEC, NOTES, self.zip, URL, "abc1234", self.setup, SETUP_URL,
                            today=datetime.date(2026, 12, 20))
        self.assertEqual(man["format"], 2)
        self.assertEqual(man["windows"]["installer"]["url"], SETUP_URL)
        self.assertEqual(man["windows"]["installer"]["sha256"], hashlib.sha256(b"MZ instalador").hexdigest())
        self.assertEqual(man["windows"]["installer"]["size"], len(b"MZ instalador"))
        self.assertEqual(man["version"], "0.2.0")
        self.assertEqual(man["date"], "2026-12-20")
        self.assertEqual(man["windows"]["sha256"], hashlib.sha256(b"PK conteudo de teste").hexdigest())
        self.assertEqual(man["windows"]["size"], len(b"PK conteudo de teste"))
        self.assertEqual([n["version"] for n in man["notes"]], ["0.2.0", "0.1.0"])
        self.assertEqual(man["notes"][0]["items"], ["Novidade que continua", "Outra"])
        self.assertIn("- Novidade que continua", body)

    def test_tag_diferente_do_pubspec_e_recusada(self):
        with self.assertRaisesRegex(m.ReleaseError, "não bate"):
            m.build("v0.2.1", PUBSPEC, NOTES, self.zip, URL, "", self.setup, SETUP_URL)

    def test_sem_notas_da_versao_e_recusada(self):
        with self.assertRaisesRegex(m.ReleaseError, "sem a entrada"):
            m.build("v0.2.0", PUBSPEC, "## 0.1.0 – x\n- a\n", self.zip, URL, "", self.setup, SETUP_URL)

    def test_tag_invalida_e_url_http(self):
        with self.assertRaises(m.ReleaseError):
            m.build("0.2", PUBSPEC, NOTES, self.zip, URL, "", self.setup, SETUP_URL)
        with self.assertRaisesRegex(m.ReleaseError, "https"):
            m.build("v0.2.0", PUBSPEC, NOTES, self.zip, "http://x/y.zip", "", self.setup, SETUP_URL)

    def test_linha_de_comando(self):
        out = os.path.join(self.tmp.name, "m.json")
        pub = os.path.join(self.tmp.name, "pubspec.yaml")
        notes = os.path.join(self.tmp.name, "n.md")
        with open(pub, "w", encoding="utf-8") as f:
            f.write(PUBSPEC)
        with open(notes, "w", encoding="utf-8") as f:
            f.write(NOTES)
        args = ["--tag", "v0.2.0", "--zip", self.zip, "--url", URL, "--installer", self.setup,
                "--installer-url", SETUP_URL, "--pubspec", pub, "--notes", notes, "--out", out]
        self.assertEqual(m.main(args), 0)
        with open(out, encoding="utf-8") as f:
            self.assertEqual(json.load(f)["version"], "0.2.0")
        self.assertEqual(m.main(args[:2] + ["--check-only"] + args[2:]), 0)
        self.assertEqual(m.main(["--tag", "v9.9.9"] + args[2:] + ["--check-only"]), 1)

    def test_notas_do_repositorio_batem_com_o_pubspec(self):
        with open(os.path.join(m.APP, "pubspec.yaml"), encoding="utf-8") as f:
            pv = m.pubspec_version(f.read())
        with open(os.path.join(m.APP, "NOTAS-DE-VERSAO.md"), encoding="utf-8") as f:
            notes = m.parse_notes(f.read())
        self.assertTrue(any(n["version"] == pv and n["items"] for n in notes))


if __name__ == "__main__":
    unittest.main()
