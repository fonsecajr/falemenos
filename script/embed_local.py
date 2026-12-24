"""Combine a relocatable CPython 3.12 and FaleMenos's local venv for personal use."""
from pathlib import Path
import subprocess
import sys
import sysconfig
import tempfile

from prepare_runtime import PYTHON, audit, copy_interpreter, copy_tree, defer_plotting, excluded, fetch


def embed(output):
    if sys.version_info[:2] != (3, 12) or sys.prefix == sys.base_prefix:
        raise SystemExit("Execute com o ambiente virtual criado por setup_runtime.sh.")
    if output.exists():
        raise SystemExit("Use uma nova pasta para o motor.")
    with tempfile.TemporaryDirectory() as work:
        base = Path(sys.base_prefix)
        # Framework and Homebrew interpreters refer to system-wide installations.
        if not (base / "BUILD").is_file() or not (base / "bin/python3.12").is_file():
            archive = Path(work) / "python.tar.gz"
            fetch(PYTHON, archive, "608715a9847420a9928bdf8d2fb8138b85fdd688880a5f957c25513160597255", False)
            subprocess.run(["/usr/bin/tar", "-xzf", archive, "-C", work], check=True)
            base = Path(work) / "python"
        packages = copy_interpreter(base, output)
    source = Path(sysconfig.get_path("purelib"))
    if any(p.is_symlink() for p in source.rglob("*")):
        raise SystemExit("Há links simbólicos no ambiente. Use um ambiente virtual limpo.")
    copy_tree(source, packages, lambda p: excluded(p) or p.parts[0] in {"pip", "bin"}
              or p.parts[0].startswith("pip-") or str(p) in {
                  "torch/include", "torch/share", "torch/bin/protoc", "torch/bin/protoc-3.13.0.0",
                  "onnxruntime/datasets"})
    defer_plotting(packages)
    # The local interpreter doesn't use the Developer ID distribution flow.
    for binary in audit(output):
        subprocess.run(["/usr/bin/codesign", "--force", "--timestamp=none", "-s", "-", binary],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    subprocess.run([output / "bin/python3", "-IB", "-c", """
from pathlib import Path
import sys
import cv2, mediapipe, numpy, onnxruntime, sentencepiece, torch, safetensors, einops
root = Path(sys.executable).resolve().parents[1]
assert Path(sys.prefix).resolve() == root
assert all(Path(p).resolve().is_relative_to(root) for p in sys.path), sys.path
"""], check=True)


if __name__ == "__main__":
    embed(Path(sys.argv[1]).resolve())
