#!/usr/bin/env python3
"""Pack the Core X vault.wim (LZX) from run/shellpayload-c56 and write a SHA-256 manifest.

MAS_AIO.cmd is excluded by construction (it must never enter the vault).
The script is read-only with respect to the source tree; staging is a hardlink copy
(falling back to a regular copy) and is removed after capture unless --keep-staging.
"""

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EXCLUDE_NAMES = {"mas_aio.cmd"}
SCHEMA = "corex/vault-manifest.v1"


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def rel_posix(path: Path, base: Path) -> str:
    return path.relative_to(base).as_posix()


def stage_tree(source: Path, stage: Path):
    if stage.exists():
        shutil.rmtree(stage)
    stage.mkdir(parents=True)
    files = []
    excluded = []
    for dirpath, dirnames, filenames in os.walk(source):
        dirnames.sort()
        filenames.sort()
        for name in filenames:
            src = Path(dirpath) / name
            rel = src.relative_to(source)
            if name.lower() in EXCLUDE_NAMES:
                excluded.append(
                    {
                        "path": rel.as_posix(),
                        "reason": "quarantined by Defender 2025-12-25 01:44:45, ThreatID 2147916991; must never enter vault.wim",
                    }
                )
                continue
            dst = stage / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            try:
                os.link(src, dst)
            except OSError:
                shutil.copy2(src, dst)
            files.append(rel.as_posix())
    return files, excluded


def run(cmd, label):
    printable = " ".join(str(c) for c in cmd)
    print(f"[vault] {label}: {printable}", flush=True)
    res = subprocess.run([str(c) for c in cmd], text=True, capture_output=True)
    if res.returncode != 0:
        sys.stderr.write(res.stdout)
        sys.stderr.write(res.stderr)
        raise SystemExit(f"{label} failed with exit code {res.returncode}")
    return res


def main() -> int:
    ap = argparse.ArgumentParser(description="Build Core X vault.wim (LZX) and SHA-256 manifest")
    ap.add_argument("--source", default=str(ROOT / "run" / "shellpayload-c56"))
    ap.add_argument("--out", default=str(ROOT / "run" / "vault" / "vault.wim"))
    ap.add_argument("--manifest", default=str(ROOT / "catalog" / "vault.manifest.json"))
    ap.add_argument("--staging", default=str(ROOT / "run" / "vault-stage"))
    ap.add_argument("--wimlib", default=str(ROOT / "run" / "wimlib145" / "wimlib-imagex.exe"))
    ap.add_argument("--threads", type=int, default=2)
    ap.add_argument("--keep-staging", action="store_true")
    args = ap.parse_args()

    source = Path(args.source).resolve()
    out = Path(args.out).resolve()
    manifest_path = Path(args.manifest).resolve()
    staging = Path(args.staging).resolve()
    wimlib = Path(args.wimlib).resolve()

    if not source.is_dir():
        return fail(f"source directory not found: {source}")
    if not wimlib.is_file():
        return fail(f"wimlib-imagex not found: {wimlib}")
    if out == source or source in out.parents:
        return fail("output wim must be outside the source tree")
    out.parent.mkdir(parents=True, exist_ok=True)

    files, excluded = stage_tree(source, staging)
    if excluded:
        print("[vault] excluded:", ", ".join(e["path"] for e in excluded), flush=True)
    else:
        print("[vault] MAS_AIO.cmd not present in source; nothing excluded", flush=True)

    entries = []
    total_bytes = 0
    for rel in sorted(files):
        p = staging / rel
        size = p.stat().st_size
        digest = sha256_file(p)
        entries.append({"path": rel, "size": size, "sha256": digest})
        total_bytes += size
    tree_lines = "".join(f"{e['sha256']}  {e['size']}  {e['path']}\n" for e in entries)
    tree_sha = hashlib.sha256(tree_lines.encode("utf-8")).hexdigest()

    tmp_wim = out.with_name(out.name + ".tmp")
    if tmp_wim.exists():
        tmp_wim.unlink()
    capture = run(
        [
            wimlib,
            "capture",
            staging,
            tmp_wim,
            "Core X Vault",
            "--compress=LZX",
            "--threads=%d" % args.threads,
            "--no-acls",
        ],
        "capture",
    )
    info = run([wimlib, "info", tmp_wim], "info")
    listing = run([wimlib, "dir", tmp_wim], "dir")
    if "mas_aio" in listing.stdout.lower():
        tmp_wim.unlink(missing_ok=True)
        return fail("MAS_AIO.cmd found in WIM listing; refusing to publish vault.wim")
    run([wimlib, "verify", tmp_wim], "verify")
    os.replace(tmp_wim, out)

    wim_sha = sha256_file(out)
    wim_size = out.stat().st_size

    manifest = {
        "schema": SCHEMA,
        "createdAtUtc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "imageName": "Core X Vault",
        "compression": "LZX",
        "wim": {
            "file": out.name,
            "size": wim_size,
            "sha256": wim_sha,
        },
        "source": rel_posix(source, ROOT) if ROOT in source.parents or source == ROOT else str(source),
        "fileCount": len(entries),
        "totalBytes": total_bytes,
        "treeSha256": tree_sha,
        "treeSha256Algorithm": "sha256 over sorted lines '<sha256>  <size>  <path>\\n' (two spaces)",
        "excluded": excluded,
        "files": entries,
    }
    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    manifest_bytes = (json.dumps(manifest, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    tmp_manifest = manifest_path.with_name(manifest_path.name + ".tmp")
    tmp_manifest.write_bytes(manifest_bytes)
    os.replace(tmp_manifest, manifest_path)
    # Keep a copy of the manifest next to the WIM for offline use in WinPE.
    sidecar = out.with_name(out.stem + ".manifest.json")
    sidecar.write_bytes(manifest_bytes)
    (out.parent / (out.stem + ".info.txt")).write_text(info.stdout, encoding="utf-8")
    (out.parent / (out.stem + ".dir.txt")).write_text(listing.stdout, encoding="utf-8")

    if not args.keep_staging:
        shutil.rmtree(staging, ignore_errors=True)

    print(
        "[vault] ok: %s (%d bytes, sha256 %s); files=%d total=%d treeSha256=%s; manifest=%s"
        % (out, wim_size, wim_sha, len(entries), total_bytes, tree_sha, manifest_path),
        flush=True,
    )
    print("[vault] capture: " + capture.stdout.strip().splitlines()[0] if capture.stdout.strip() else "[vault] capture: ok", flush=True)
    return 0


def fail(msg: str) -> int:
    sys.stderr.write("[vault] error: " + msg + "\n")
    return 1


if __name__ == "__main__":
    sys.exit(main())
