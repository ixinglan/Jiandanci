#!/usr/bin/env python3
"""跨语言一致性夹具的 Python 侧裁判。

stdin  -> {"pairs": [{"a": str, "b": str}, ...]}
stdout -> {"pairs": [{"a": str, "b": str, "py": bool}, ...]}

只依赖标准库 + 同目录的 senses.py，不装任何包。
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "content"))

from senses import senses_conflict  # noqa: E402


def main() -> int:
    payload = json.load(sys.stdin)
    out = []
    for p in payload["pairs"]:
        a, b = p["a"], p["b"]
        out.append({"a": a, "b": b, "py": bool(senses_conflict(a, b))})
    json.dump({"pairs": out}, sys.stdout, ensure_ascii=False)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())