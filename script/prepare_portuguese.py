#!/usr/bin/env python3
"""Cut talking-face video into the mouth and face crops the FLARE reader expects.

    python script/prepare_portuguese.py --manifest clips.jsonl --flare "$FLARE" --out data

Each manifest line is a JSON object with "id", "video" and "text", plus optional
"start" and "end" seconds and a "speaker". A transcript must match what is said
in its clip: the reader's accuracy is capped by the accuracy of the text. Write
numbers as spoken, for example "vinte reais", not "R$ 20".

Every clip is sampled at 25 fps, tracked with the bundled MediaPipe landmarks
and aligned by the same four anchors, reference canvas and smoothing the live
reader uses. The script writes

    face/<id>.mp4, lip/<id>.mp4   96x96 grayscale mouth and face, 25 fps
    {split}.tsv, {split}.wrd      FLARE rows and one lowercase transcript each

Clips without a steady single face are skipped and counted. When the manifest
names speakers, --holdout moves whole speakers, so no voice sits in both splits.

Tracking runs in one process at a few times real time. Split a large manifest
by speaker and run several copies on disjoint parts, then join the outputs.
"""
from __future__ import annotations

import argparse
from collections import Counter
import json
from pathlib import Path
import random
import sys

import cv2
import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Engine"))
sys.path.insert(0, str(ROOT / "script"))
from build_vocabulary import normalise
from flanchors import anchors, interpolate
from flcrops import CropParams, face_crops, lip_crops, aligned_mouth, _smoothed

FPS = 25
MIN_FRAMES, MAX_FRAMES = 12, 490  # Half a second, and where the live capture ends
MAX_GAP = 8  # Missing frames that interpolation may bridge between two faces


def segment(video: Path, start: float, end: float | None) -> list[np.ndarray]:
    """Part of a video at 25 fps. Each period takes the frame at its midpoint, as live.py does.

    At most one frame beyond MAX_FRAMES is read, so a longer clip is known to be too long.
    """
    capture = cv2.VideoCapture(str(video))
    try:
        fps = capture.get(cv2.CAP_PROP_FPS) or FPS
        first = round(start * fps)
        last = min(int(capture.get(cv2.CAP_PROP_FRAME_COUNT)), round(end * fps) if end else first + MAX_FRAMES * 4)
        capture.set(cv2.CAP_PROP_POS_FRAMES, first)
        frames = []
        for index in range(first, last):
            ok, frame = capture.read()
            if not ok:
                break
            frames.append((index / fps, frame))
    finally:
        capture.release()
    if len(frames) < 2:
        return []
    times = np.array([t for t, _ in frames])
    periods = np.arange(times[0], times[-1] + .02, .04)
    picks = np.searchsorted((times[1:] + times[:-1]) / 2, periods)[:MAX_FRAMES + 1]
    return [frames[min(j, len(frames) - 1)][1] for j in picks]


def crops(frames: list[np.ndarray], detect, params: CropParams, *, vsr_crop=False) -> tuple[np.ndarray, np.ndarray, str | None]:
    """Aligned mouth and face crops, or the reason the clip cannot train the reader."""
    marks = []
    for index, frame in enumerate(frames):
        landmarks = detect(frame, index * 1000 // FPS)
        marks.append(None if landmarks is None else anchors(landmarks))
    gap = longest = 0
    for mark in marks:
        gap = gap + 1 if mark is None else 0
        longest = max(longest, gap)
    missing = sum(mark is None for mark in marks)
    if len(marks) < MIN_FRAMES or longest > MAX_GAP or missing > len(marks) // 10:
        return None, None, "without a steady face"
    marks = interpolate(marks)
    gray = [cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY) for frame in frames]
    if vsr_crop:
        lips = np.stack([aligned_mouth(frame, _smoothed(marks, i, params.smoothing_window), params.lip_reference)
                         for i, frame in enumerate(gray)])
    else:
        lips = lip_crops(gray, marks, params)
    return lips, face_crops(gray, marks, params), None


def write(path: Path, frames: np.ndarray) -> None:
    writer = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), FPS, (96, 96))
    if not writer.isOpened():
        raise SystemExit(f"Cannot write {path}. This OpenCV build lacks an mp4 encoder.")
    writer.set(cv2.VIDEOWRITER_PROP_QUALITY, 100)
    for frame in frames:
        writer.write(cv2.cvtColor(frame, cv2.COLOR_GRAY2BGR))
    writer.release()


def read_manifest(path: Path) -> list[dict]:
    rows = []
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip():
            continue
        try:
            row = json.loads(line)
            uid, text = str(row["id"]), normalise(str(row["text"]))
            plain = text and Path(uid).name == uid and "/" not in uid and "\\" not in uid
        except (KeyError, TypeError, ValueError):
            plain = False
        if not plain:
            raise SystemExit(f"{path}:{number}: each line needs a plain id, a video and a text")
        rows.append({"id": uid, "video": Path(row["video"]), "text": text,
                     "start": row.get("start"), "end": row.get("end"), "speaker": row.get("speaker")})
    if not rows:
        raise SystemExit(f"{path}: no clips")
    if len({row["id"] for row in rows}) != len(rows):
        raise SystemExit(f"{path}: ids repeat. Each clip needs its own id.")
    return rows


def split(rows: list[dict], holdout: float, seed: int) -> tuple[list[dict], list[dict]]:
    """Hold out a share of the clips. Speakers move whole, so no voice sits in both splits."""
    rng = random.Random(seed)
    speakers = sorted({str(row["speaker"]) for row in rows if row.get("speaker")})
    wanted = holdout * len(rows)
    if len(speakers) > 1:
        held, count = set(), 0
        for speaker in rng.sample(speakers, len(speakers)):
            if count >= wanted and len(held) < len(speakers):
                break
            held.add(speaker)
            count += sum(str(row.get("speaker")) == speaker for row in rows)
        return ([row for row in rows if str(row.get("speaker")) not in held],
                [row for row in rows if str(row.get("speaker")) in held])
    rng.shuffle(rows)
    cut = max(1, round(wanted))
    return rows[cut:], rows[:cut]


def prepare(rows: list[dict], out: Path, detect, params: CropParams, *, vsr_crop=False) -> tuple[list, Counter]:
    """Write the crops of every usable clip. Returns the kept rows and why the others were skipped."""
    kept, skipped = [], Counter()
    for row in rows:
        frames = segment(row["video"], float(row.get("start") or 0), row.get("end"))
        if not MIN_FRAMES <= len(frames) <= MAX_FRAMES:
            skipped["longer than 19 seconds" if len(frames) > MAX_FRAMES else "shorter than half a second"] += 1
            continue
        lip, face, reason = crops(frames, detect, params, vsr_crop=vsr_crop)
        if reason:
            skipped[reason] += 1
            continue
        write(out / "lip" / f"{row['id']}.mp4", lip)
        write(out / "face" / f"{row['id']}.mp4", face)
        kept.append((row, len(frames)))
    return kept, skipped


def save(out: Path, name: str, kept: list) -> None:
    lines, words = ["."], []  # Paths are relative to this folder, so the dataset can move
    for row, frames in kept:
        uid = row["id"]
        lines.append(f"{uid}\tface/{uid}.mp4\tlip/{uid}.mp4\tnull\t{frames}\t{frames * 640}")
        words.append(row["text"])
    (out / f"{name}.tsv").write_text("\n".join(lines) + "\n", encoding="utf-8")
    (out / f"{name}.wrd").write_text("\n".join(words) + ("\n" if words else ""), encoding="utf-8")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--manifest", type=Path, required=True, help="JSON lines: id, video, text, start, end, speaker")
    ap.add_argument("--flare", type=Path, required=True, help="FLARE pack with manifest.json and landmarks.task")
    ap.add_argument("--out", type=Path, required=True, help="Dataset folder to create")
    ap.add_argument("--holdout", type=float, default=0.05, help="Share of the clips held out for validation")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--vsr-crop", action="store_true", help="Use the live VSR-PT mouth transform for evaluation")
    args = ap.parse_args()
    if not 0 < args.holdout < 1:
        ap.error("--holdout is a share between 0 and 1")
    from flface import FaceTracker
    params = CropParams.from_dict(json.loads((args.flare / "manifest.json").read_text())["preprocess"])
    tracker = FaceTracker(args.flare / "landmarks.task")
    for name in ("lip", "face"):
        (args.out / name).mkdir(parents=True, exist_ok=True)
    for name, part in zip(("train", "valid"), split(read_manifest(args.manifest), args.holdout, args.seed)):
        if not part:
            raise SystemExit(f"Nothing left for {name}. Lower --holdout or add clips.")
        kept, skipped = prepare(part, args.out, tracker.detect, params, vsr_crop=args.vsr_crop)
        save(args.out, name, kept)
        report = ", ".join(f"{count} {why}" for why, count in sorted(skipped.items()))
        print(f"{name}: kept {len(kept)} clips" + (f"; skipped {report}" if report else ""))


if __name__ == "__main__":
    main()
