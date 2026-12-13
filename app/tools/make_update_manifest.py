#!/usr/bin/env python3
"""Gera o playvs-update.json e o texto da versão (spec 0005, R13).

Uso no CI de versão:
  python3 app/tools/make_update_manifest.py --tag v0.3.1 \
      --zip playvs-windows-0.3.1.zip --url https://github.com/.../download/v0.3.1/playvs-windows-0.3.1.zip \
      --installer playvs-setup-0.3.1.exe --installer-url https://github.com/.../download/v0.3.1/playvs-setup-0.3.1.exe \
      --commit abc1234 --out playvs-update.json --body-out notas.md

Formato 2 (ADR-007): o app atualiza pelo instalador; as versões de formato 1 (0.1.0 a 0.3.0)
recusam o manifesto e pedem o download à mão.

Recusa a tag se ela não bater com o version do pubspec ou se faltar a entrada nas notas.
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
APP = os.path.join(os.path.dirname(HERE), "playvs")
HEADING = re.compile(r"^##\s+v?(\d+\.\d+\.\d+)\s*(?:[–—-]\s*(.*))?$")
MAX_NOTES = 20


class ReleaseError(Exception):
    pass


def semver(text):
    m = re.fullmatch(r"v?(\d+)\.(\d+)\.(\d+)", text.strip())
    if not m:
        raise ReleaseError(f'versão inválida: "{text}" (esperado vMAJOR.MINOR.PATCH)')
    return tuple(int(x) for x in m.groups())


def pubspec_version(text):
    m = re.search(r"^version:\s*(\d+\.\d+\.\d+)(?:\+\d+)?\s*$", text, re.M)
    if not m:
        raise ReleaseError("pubspec.yaml sem version: MAJOR.MINOR.PATCH")
    return m.group(1)


def parse_notes(markdown):
    """Mesma regra do app (lib/update/release_notes.dart)."""
    notes, cur = [], None
    for raw in markdown.splitlines():
        line = raw.rstrip()
        h = HEADING.match(line.strip())
        if h:
            cur = {"version": h.group(1), "date": (h.group(2) or "").strip(), "items": []}
            notes.append(cur)
            continue
        if cur is None:
            continue
        if line.startswith("#"):
            cur = None
            continue
        t = line.strip()
        if t.startswith("- ") or t.startswith("* "):
            cur["items"].append(t[2:].strip())
        elif t and cur["items"] and raw.startswith(" "):
            cur["items"][-1] += " " + t
    notes.sort(key=lambda n: semver(n["version"]), reverse=True)
    return notes


def sha256_of(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def file_entry(path, url):
    if not url.startswith("https://"):
        raise ReleaseError("o endereço precisa ser https://")
    return {"url": url, "sha256": sha256_of(path), "size": os.path.getsize(path)}


def build(tag, pubspec_text, notes_text, zip_path, url, commit, installer_path, installer_url, today=None):
    version = semver(tag)
    vtext = "%d.%d.%d" % version
    pv = pubspec_version(pubspec_text)
    if pv != vtext:
        raise ReleaseError(f"a tag {tag} não bate com o version do pubspec ({pv})")
    notes = parse_notes(notes_text)
    mine = [n for n in notes if n["version"] == vtext]
    if not mine or not mine[0]["items"]:
        raise ReleaseError(f"NOTAS-DE-VERSAO.md sem a entrada (com itens) da versão {vtext}")
    upto = [n for n in notes if semver(n["version"]) <= version][:MAX_NOTES]
    manifest = {
        "format": 2,
        "version": vtext,
        "date": (today or datetime.date.today()).isoformat(),
        "commit": commit,
        "windows": {**file_entry(zip_path, url), "installer": file_entry(installer_path, installer_url)},
        "notes": upto,
    }
    body = "\n".join(["## Novidades", ""] + [f"- {i}" for i in mine[0]["items"]] + [
        "",
        "**Para instalar:** baixe o `playvs-setup-*.exe` e abra. Se o Windows mostrar \"O Windows protegeu "
        "o computador\", clique em \"Mais informações\" e \"Executar assim mesmo\" (o instalador não é "
        "assinado). Depois disso o app avisa e se atualiza sozinho.",
        "",
        "O `.zip` é a mesma versão sem instalador: extraia numa pasta e abra o `playvs.exe`.",
        "",
    ])
    return manifest, body


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--tag", required=True)
    ap.add_argument("--zip", required=True)
    ap.add_argument("--url", required=True)
    ap.add_argument("--installer", default="")
    ap.add_argument("--installer-url", default="")
    ap.add_argument("--commit", default="")
    ap.add_argument("--pubspec", default=os.path.join(APP, "pubspec.yaml"))
    ap.add_argument("--notes", default=os.path.join(APP, "NOTAS-DE-VERSAO.md"))
    ap.add_argument("--out", required=True)
    ap.add_argument("--body-out")
    ap.add_argument("--check-only", action="store_true", help="só confere tag, pubspec e notas")
    a = ap.parse_args(argv)
    try:
        with open(a.pubspec, encoding="utf-8") as f:
            pubspec = f.read()
        with open(a.notes, encoding="utf-8") as f:
            notes = f.read()
        if a.check_only:
            vtext = "%d.%d.%d" % semver(a.tag)
            if pubspec_version(pubspec) != vtext:
                raise ReleaseError(f"a tag {a.tag} não bate com o version do pubspec ({pubspec_version(pubspec)})")
            if not any(n["version"] == vtext and n["items"] for n in parse_notes(notes)):
                raise ReleaseError(f"NOTAS-DE-VERSAO.md sem a entrada (com itens) da versão {vtext}")
            print(f"ok: {vtext}")
            return 0
        if not a.installer or not a.installer_url:
            raise ReleaseError("faltam --installer e --installer-url")
        manifest, body = build(a.tag, pubspec, notes, a.zip, a.url, a.commit, a.installer, a.installer_url)
    except (ReleaseError, OSError) as e:
        print(f"erro: {e}", file=sys.stderr)
        return 1
    with open(a.out, "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
        f.write("\n")
    if a.body_out:
        with open(a.body_out, "w", encoding="utf-8") as f:
            f.write(body)
    print(json.dumps({k: manifest[k] for k in ("version", "date", "commit")}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
