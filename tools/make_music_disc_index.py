#!/usr/bin/env python3
"""
make_music_disc_index.py — SnowLotus (雪莲) v1.2 数据音乐光盘刻前索引与校验清单生成工具
零第三方依赖（纯 Python 3 标准库）。

用法:
  python3 tools/make_music_disc_index.py /path/to/music_disc_root [--volume-name MUSIC_BDXL_01]

生成文件（位于目录根部）:
  1. snowlotus-index.json — 专辑树、封面路径、曲目采样率/时长与 SHA-256（插盘 0.5 秒秒开 200+ 专辑）
  2. SHA256SUMS.txt       — 标准全盘文件 SHA-256 清单（支持雪莲静默读错重读校验与跨平台核验）
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import struct
import sys
import wave
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

AUDIO_EXTS = {".wav", ".flac", ".m4a", ".aif", ".aiff", ".mp3"}
COVER_STEMS = {"cover", "folder", "front", "album"}
COVER_EXTS = {".jpg", ".jpeg", ".png", ".webp"}
SKIP_DIRS = {"_MACOSX", "__MACOSX", "System Volume Information", "$RECYCLE.BIN"}


def natural_key(s: str) -> List[Any]:
    return [int(tok) if tok.isdigit() else tok.lower() for tok in re.split(r"(\d+)", s)]


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def probe_wav(path: Path) -> Tuple[Optional[float], Optional[int], Optional[int], Optional[float]]:
    try:
        with wave.open(str(path), "rb") as w:
            sr = float(w.getframerate())
            ch = int(w.getnchannels())
            bits = int(w.getsampwidth() * 8)
            frames = int(w.getnframes())
            dur = frames / sr if sr > 0 else None
            return sr, ch, bits, dur
    except Exception:
        return None, None, None, None


def probe_flac(path: Path) -> Tuple[Optional[float], Optional[int], Optional[int], Optional[float]]:
    """Parse FLAC STREAMINFO metadata block directly in pure Python."""
    try:
        with path.open("rb") as f:
            header = f.read(42)
            if len(header) < 42 or header[:4] != b"fLaC":
                return None, None, None, None
            block_type = header[4] & 0x7F
            if block_type != 0:
                return None, None, None, None
            # STREAMINFO bytes 10..17 contain sample rate (20b), channels-1 (3b), bps-1 (5b), total_samples (36b)
            info = header[8:42]
            packed = struct.unpack(">Q", info[10:18])[0]
            sr = (packed >> 44) & 0xFFFFF
            ch = ((packed >> 41) & 0x7) + 1
            bits = ((packed >> 36) & 0x1F) + 1
            total_samples = packed & 0xFFFFFFFFF
            dur = (total_samples / float(sr)) if sr > 0 and total_samples > 0 else None
            return float(sr) if sr > 0 else None, ch, bits, dur
    except Exception:
        return None, None, None, None


def probe_audio_meta(path: Path) -> Tuple[Optional[float], Optional[int], Optional[int], Optional[float]]:
    ext = path.suffix.lower()
    if ext == ".wav":
        return probe_wav(path)
    if ext == ".flac":
        return probe_flac(path)
    return None, None, None, None


def build_index(root: Path, volume_name: str) -> Tuple[Dict[str, Any], List[str]]:
    albums_map: Dict[Path, List[Path]] = {}
    covers_map: Dict[Path, Path] = {}
    all_files: List[Path] = []

    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(
            [d for d in dirnames if not d.startswith(".") and d not in SKIP_DIRS],
            key=natural_key,
        )
        cur = Path(dirpath)
        for fname in sorted(filenames, key=natural_key):
            if fname.startswith(".") or fname in {"snowlotus-index.json", "SHA256SUMS.txt"}:
                continue
            fpath = cur / fname
            if not fpath.is_file():
                continue
            all_files.append(fpath)
            ext = fpath.suffix.lower()
            if ext in AUDIO_EXTS:
                albums_map.setdefault(cur, []).append(fpath)
            elif ext in COVER_EXTS:
                stem = fpath.stem.lower()
                if stem in COVER_STEMS or cur not in covers_map:
                    covers_map[cur] = fpath

    # Hash all files once
    file_hashes: Dict[Path, str] = {}
    sha_lines: List[str] = []
    all_files.sort(key=lambda p: p.relative_to(root).as_posix())
    total = len(all_files)
    for idx, fpath in enumerate(all_files, 1):
        rel = fpath.relative_to(root).as_posix()
        digest = sha256_file(fpath)
        file_hashes[fpath] = digest
        sha_lines.append(f"{digest}  {rel}")
        if idx % 20 == 0 or idx == total:
            print(f"[{idx}/{total}] {rel}", file=sys.stderr)

    albums: List[Dict[str, Any]] = []
    for folder in sorted(albums_map.keys(), key=lambda p: natural_key(p.relative_to(root).as_posix())):
        rel_dir = folder.relative_to(root).as_posix()
        parts = [] if rel_dir == "." else rel_dir.split("/")
        title = parts[-1] if parts else volume_name
        artist = parts[-2] if len(parts) >= 2 else ""
        cover_rel = covers_map[folder].relative_to(root).as_posix() if folder in covers_map else None

        tracks_out: List[Dict[str, Any]] = []
        for tpath in sorted(albums_map[folder], key=lambda p: natural_key(p.name)):
            sr, ch, bits, dur = probe_audio_meta(tpath)
            entry: Dict[str, Any] = {
                "path": tpath.relative_to(root).as_posix(),
                "filename": tpath.name,
                "title": tpath.stem,
                "sha256": file_hashes[tpath],
            }
            if sr is not None:
                entry["sampleRate"] = sr
            if ch is not None:
                entry["channels"] = ch
            if bits is not None:
                entry["bitDepth"] = bits
            if dur is not None:
                entry["duration"] = round(dur, 4)
            tracks_out.append(entry)

        albums.append(
            {
                "id": rel_dir,
                "title": title,
                "artist": artist,
                "folder": rel_dir,
                "cover": cover_rel,
                "tracks": tracks_out,
            }
        )

    index_doc = {
        "version": 1,
        "generatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "volumeName": volume_name,
        "albumCount": len(albums),
        "trackCount": sum(len(a["tracks"]) for a in albums),
        "albums": albums,
    }
    return index_doc, sha_lines


def main() -> int:
    parser = argparse.ArgumentParser(description="为雪莲 v1.2 数据音乐光盘生成 snowlotus-index.json 与 SHA256SUMS.txt")
    parser.add_argument("root", type=Path, help="待刻录音乐源目录")
    parser.add_argument("--volume-name", default=None, help="光盘卷标名（默认取源目录名）")
    args = parser.parse_args()

    root = args.root.resolve()
    if not root.is_dir():
        print(f"错误：目录不存在 {root}", file=sys.stderr)
        return 1

    vol_name = args.volume_name or root.name
    index_doc, sha_lines = build_index(root, vol_name)

    index_path = root / "snowlotus-index.json"
    sums_path = root / "SHA256SUMS.txt"

    index_path.write_text(json.dumps(index_doc, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    sums_path.write_text("\n".join(sha_lines) + ("\n" if sha_lines else ""), encoding="utf-8")

    print(
        f"完成：{index_doc['albumCount']} 张专辑，{index_doc['trackCount']} 首音频，{len(sha_lines)} 项哈希。\n"
        f"  索引：{index_path}\n"
        f"  清单：{sums_path}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
