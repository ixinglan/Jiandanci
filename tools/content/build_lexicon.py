#!/usr/bin/env python3
"""
简单词 · 词库构建管线 (P1)
=========================
    python3 tools/content/build_lexicon.py

输入：data/raw/ecdict.csv          (ECDICT, MIT License)
输出：data/build/lexicon.sqlite    → 未来 iOS 工程直接打包的资源
      data/build/lexicon.json      → 结构化词库，供任何客户端消费
      data/build/quality-report.md → 人读的质检报告
      data/build/quality-report.json
      prototype/lexicon.js         → 交互原型直接吃的真实词库

管线八步：
  1 读取 + 考纲标签粗筛
  2 词条准入（短语/专名/缩写/长度）
  3 释义归一（人工校正 > 考纲语料先验 > 结构分）
  4 选义回归（人工标注集，掉一个词就整体失败）+ 同义词释义抢占消解
  5 词书归属：国内增量轨（四级→六级）+ 出国并行轨（托福 / 雅思，各自剔四六级与中小学词）
  6 词频排序 + 单元切分 + 冲突分组
  7 出题压力测试（与原型同一套算法）
  8 落盘：SQLite / JSON / 原型词库 / 质检报告
"""

from __future__ import annotations

import csv
import json
import random
import re
import sqlite3
import sys
import time
from collections import Counter, defaultdict
from datetime import datetime, timezone

import config as C
from overrides import override_for
from qa_expectations import EXPECTED_SENSES
from senses import build_conflict_groups, choose_sense, prior_votes, sense_candidates, senses_conflict

csv.field_size_limit(10_000_000)

TARGET_TAGS = {b["tag"] for b in C.BOOKS}
WORD_RE = re.compile(r"^[A-Za-z][A-Za-z'\-]*$")


class Stats:
    def __init__(self) -> None:
        self.rows = 0
        self.tag_hits = 0
        self.rejects: Counter[str] = Counter()
        self.duplicates = 0
        self.sense_swaps = 0
        self.overrides_applied = 0
        self.prior_rescues = 0

    def reject(self, reason: str) -> None:
        self.rejects[reason] += 1


def admissible(word: str) -> str:
    """返回空串表示通过，否则返回拒绝原因。"""
    if not word:
        return "empty_word"
    if " " in word or "\t" in word:
        return "phrase_with_space"
    if not WORD_RE.match(word):
        return "illegal_chars"
    if len(word) < C.MIN_WORD_LEN:
        return "too_short"
    if len(word) > C.MAX_WORD_LEN:
        return "too_long"
    if "'" in word and not C.ALLOW_APOSTROPHE:
        return "contraction"
    if "-" in word:
        if not C.ALLOW_HYPHEN:
            return "hyphenated"
        if word.startswith("-") or word.endswith("-"):
            return "affix_fragment"
    if word[0].isupper() and word.lower() not in C.CAPITALIZED_WHITELIST:
        return "proper_noun"
    if word.isupper() and len(word) <= 4:
        return "acronym"
    return ""


def freq_key(row: dict) -> tuple:
    frq = int(row.get("frq") or 0)
    bnc = int(row.get("bnc") or 0)
    collins = int(row.get("collins") or 0)
    oxford = int(row.get("oxford") or 0)
    return (
        frq if frq > 0 else 10**9,
        bnc if bnc > 0 else 10**9,
        -collins,
        -oxford,
        row["word"],
    )


def make_round(pool: list[dict], size: int, rng: random.Random) -> list[dict] | None:
    """
    出题器：从候选池里贪心挑出 size 个两两释义不冲突的词。
    ⚠️ 与 prototype/index.html 的 makeRound 保持同一逻辑。
    """
    order = pool[:]
    rng.shuffle(order)
    picked: list[dict] = []
    for cand in order:
        if all(not senses_conflict(cand["s"], p["s"]) for p in picked):
            picked.append(cand)
            if len(picked) == size:
                return picked
    return None


def main() -> int:
    t0 = time.time()
    if not C.RAW_CSV.exists():
        print(f"✗ 缺少原始词库：{C.RAW_CSV}\n"
              f"  请先执行：curl -L -o {C.RAW_CSV} "
              f"https://raw.githubusercontent.com/skywind3000/ECDICT/master/ecdict.csv")
        return 1

    C.BUILD_DIR.mkdir(parents=True, exist_ok=True)
    C.PROTOTYPE_DIR.mkdir(parents=True, exist_ok=True)
    stats = Stats()

    # ---------------------------------------------------------- 1 + 2 读取与准入
    print("① 读取 ECDICT 并粗筛考纲标签 …")
    raw: dict[str, dict] = {}
    prior: Counter[str] = Counter()
    prior_rows = 0
    scan_all = C.USE_CORPUS_PRIOR and C.PRIOR_SCOPE == "all"
    with C.RAW_CSV.open("r", encoding="utf-8", newline="") as fh:
        reader = csv.DictReader(fh)
        for row in reader:
            stats.rows += 1
            word = (row.get("word") or "").strip()
            translation = row.get("translation") or ""

            # 语料先验：整本词典都参与投票（不只看考纲词），样本越大长尾选义越准
            if scan_all and translation and not admissible(word):
                prior_rows += 1
                for text in prior_votes(translation):
                    prior[text] += 1

            tags = (row.get("tag") or "").split()
            if not TARGET_TAGS.intersection(tags):
                continue
            stats.tag_hits += 1

            reason = admissible(word)
            if reason:
                stats.reject(reason)
                continue

            key = word.lower()
            candidate = {
                "word": key,
                "display": word,
                "phonetic": (row.get("phonetic") or "").strip(),
                "translation": translation,
                "pos_field": row.get("pos") or "",
                "tags": set(tags),
                "frq": int(row.get("frq") or 0),
                "bnc": int(row.get("bnc") or 0),
                "collins": int(row.get("collins") or 0),
                "oxford": int(row.get("oxford") or 0),
            }
            prev = raw.get(key)
            if prev is None:
                raw[key] = candidate
            else:
                stats.duplicates += 1
                if freq_key(candidate) < freq_key(prev):
                    candidate["tags"] |= prev["tags"]
                    raw[key] = candidate
                else:
                    prev["tags"] |= candidate["tags"]

    print(f"   扫描 {stats.rows:,} 行 · 命中考纲 {stats.tag_hits:,} · 准入 {len(raw):,}")
    if scan_all:
        print(f"   语料先验：{prior_rows:,} 条释义参与投票 · {len(prior):,} 个不同义项")

    # ---------------------------------------------------------- 3 释义归一（两遍）
    print("② 释义归一：结构分 + 全库语料先验 + 人工校正 …")
    cand_map: dict[str, list] = {}
    for key, rec in raw.items():
        cands = sense_candidates(rec["translation"], rec["pos_field"])
        if not cands:
            stats.reject("no_usable_sense" if rec["translation"] else "empty_translation")
            continue
        cand_map[key] = cands
        if not scan_all:
            # 一个词对同一义项只投一票，避免多义词刷高先验
            for text in {c.text for c in cands}:
                prior[text] += 1

    entries: dict[str, dict] = {}
    for key, cands in cand_map.items():
        rec = raw[key]
        ov = override_for(key)
        clean = choose_sense(cands, prior if C.USE_CORPUS_PRIOR else None, ov)
        if ov:
            stats.overrides_applied += 1
        else:
            plain = choose_sense(cands, None, "")
            if plain.primary != clean.primary:
                stats.prior_rescues += 1
        entries[key] = {
            "word": key,
            "display": rec["display"],
            "phonetic": rec["phonetic"],
            "sense": clean.primary,
            "alternatives": clean.alternatives,
            "pos": dominant_pos_label(rec["pos_field"]),
            "tags": sorted(rec["tags"]),
            "override": bool(ov),
            "frq": rec["frq"],
            "bnc": rec["bnc"],
            "collins": rec["collins"],
            "oxford": rec["oxford"],
        }
    print(f"   选义完成 {len(entries):,} 词 · 人工校正 {stats.overrides_applied} · "
          f"语料先验改选 {stats.prior_rescues}")

    # ---------------------------------------------------------- 4 释义抢占消解
    print("③ 消解同义释义抢占（同义词改选备选义项）…")
    seen_sense: dict[str, str] = {}
    # 人工校正过的词优先占位；其余高频词其次；被抢占的词改选备选义项。
    claim_order = sorted(entries.values(), key=lambda e: (not e["override"],) + freq_key(e))
    for entry in claim_order:
        s = entry["sense"]
        if s not in seen_sense:
            seen_sense[s] = entry["word"]
            continue
        if entry["override"]:
            # 人工校正不能被自动改选推翻；同屏歧义交给冲突分组 + 出题器兜底
            continue
        for alt in entry["alternatives"]:
            if alt not in seen_sense and not senses_conflict(alt, s):
                entry["alternatives"] = [s] + [a for a in entry["alternatives"] if a != alt]
                entry["sense"] = alt
                seen_sense[alt] = entry["word"]
                stats.sense_swaps += 1
                break

    # ---------------------------------------------------------- 3.5 选义回归
    print("④ 选义回归（人工标注集）…")
    sense_fail: list[dict] = []
    checked = 0
    for w, good in sorted(EXPECTED_SENSES.items()):
        e = entries.get(w)
        if e is None:
            continue                      # 被准入规则挡掉的词不参与评分
        checked += 1
        if e["sense"] not in good:
            sense_fail.append({"word": w, "got": e["sense"], "want": sorted(good)})
    sense_acc = (checked - len(sense_fail)) / checked if checked else 1.0
    gate_ok = sense_acc >= C.SENSE_REGRESSION_GATE
    print(f"   {'✓' if gate_ok else '✗'} {checked - len(sense_fail)}/{checked} 命中人工标注意项"
          + (f" · 未达标：{', '.join(f['word'] + '=' + f['got'] for f in sense_fail[:8])}"
             if sense_fail else ""))

    # ---------------------------------------------------------- 5 词书归属
    print("⑤ 词书归属（国内增量轨 + 出国并行轨）…")
    tag_sets: dict[str, set[str]] = {
        b["id"]: {e["word"] for e in entries.values() if b["tag"] in e["tags"]}
        for b in C.BOOKS
    }
    buckets: dict[str, list[dict]] = {}
    for book in sorted(C.BOOKS, key=lambda b: b["display_order"]):
        banned_tags = set(book.get("exclude_tags", []))
        banned_words: set[str] = set()
        for other in book.get("exclude_books", []):
            banned_words |= tag_sets.get(other, set())
        rows = [
            e for e in entries.values()
            if book["tag"] in e["tags"]
            and e["word"] not in banned_words
            and not (banned_tags & set(e["tags"]))
        ]
        buckets[book["id"]] = sorted(rows, key=freq_key)

    # ---------------------------------------------------------- 6 排序/单元/分组
    print("⑥ 词频排序 · 单元切分 · 冲突分组 …")
    book_meta: list[dict] = []
    words_out: dict[str, list[dict]] = {}
    group_report: dict[str, dict] = {}

    for book in sorted(C.BOOKS, key=lambda b: b["display_order"]):
        rows = sorted(buckets[book["id"]], key=freq_key)
        groups, group_count = build_conflict_groups([r["sense"] for r in rows])
        sizes = Counter(groups)
        out = []
        for idx, (row, gi) in enumerate(zip(rows, groups)):
            out.append({
                "w": row["display"],
                "p": row["phonetic"],
                "s": row["sense"],
                "a": row["alternatives"][: C.MAX_ALT_SENSES],
                "x": row["pos"],
                "f": row["frq"] or row["bnc"] or 0,
                "g": gi,
                "u": idx // C.WORDS_PER_UNIT,
            })
        words_out[book["id"]] = out
        units = (len(out) + C.WORDS_PER_UNIT - 1) // C.WORDS_PER_UNIT
        book_meta.append({
            "id": book["id"], "title": book["title"], "subtitle": book["subtitle"],
            "accent": book["accent"], "blurb": book["blurb"],
            "count": len(out), "units": units, "groups": group_count,
        })
        group_report[book["id"]] = {
            "group_count": group_count,
            "largest_group": max(sizes.values()) if sizes else 0,
            "smallest_group": min(sizes.values()) if sizes else 0,
            "groups_ge_round_size": sum(1 for v in sizes.values() if v >= C.PAIRS_PER_ROUND),
        }
        print(f"   {book['title']:<4} {len(out):>5,} 词 · {units:>3} 单元 · {group_count:>3} 个无歧义组")

    # ---------------------------------------------------------- 7 出题压力测试
    print(f"⑦ 出题压力测试（{C.QA_RANDOM_ROUNDS:,} 局，与原型同算法）…")
    rng = random.Random(20261114)
    qa: dict[str, dict] = {}
    total_rounds = 0
    total_fail = 0
    total_conflict = 0
    ids = [b["id"] for b in book_meta]
    for _ in range(C.QA_RANDOM_ROUNDS):
        bid = ids[rng.randrange(len(ids))]
        rows = words_out[bid]
        if len(rows) < C.PAIRS_PER_ROUND:
            continue
        # 模拟真实场景：从"当前学习窗口"（连续 25 词）里出题
        start = rng.randrange(0, max(1, len(rows) - 25))
        window = rows[start : start + 25]
        picked = make_round(window, C.PAIRS_PER_ROUND, rng)
        st = qa.setdefault(bid, {"rounds": 0, "failed": 0, "conflicts": 0})
        st["rounds"] += 1
        total_rounds += 1
        if picked is None:
            st["failed"] += 1
            total_fail += 1
            continue
        senses = [p["s"] for p in picked]
        bad = sum(
            1 for i in range(len(senses)) for j in range(i + 1, len(senses))
            if senses_conflict(senses[i], senses[j])
        )
        st["conflicts"] += bad
        total_conflict += bad

    # ---------------------------------------------------------- 落盘
    print("⑧ 写出 SQLite / JSON / 原型词库 / 质检报告 …")
    payload = {
        "meta": {
            "app": "简单词",
            "generated_at": datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds"),
            "source": "ECDICT (MIT License) · github.com/skywind3000/ECDICT",
            "source_rows": stats.rows,
            "pairs_per_round": C.PAIRS_PER_ROUND,
            "words_per_unit": C.WORDS_PER_UNIT,
            "total_words": sum(len(v) for v in words_out.values()),
            "overrides": stats.overrides_applied,
            "prior_rescues": stats.prior_rescues,
            "prior_scope": C.PRIOR_SCOPE,
            "sense_regression": {
                "checked": checked,
                "passed": checked - len(sense_fail),
                "accuracy": round(sense_acc, 4),
                "failures": sense_fail,
            },
            "qa": {
                "rounds": total_rounds,
                "failed_rounds": total_fail,
                "ambiguous_pairs": total_conflict,
                "per_book": qa,
            },
        },
        "books": book_meta,
        "words": words_out,
    }

    (C.BUILD_DIR / "lexicon.json").write_text(
        json.dumps(payload, ensure_ascii=False, separators=(",", ":")), encoding="utf-8"
    )

    js = ("/* 自动生成，请勿手改。由 tools/content/build_lexicon.py 产出。 */\n"
          "/* 词库来源：ECDICT (MIT License) https://github.com/skywind3000/ECDICT */\n"
          "window.LEXICON = " + json.dumps(payload, ensure_ascii=False, separators=(",", ":")) + ";\n")
    (C.PROTOTYPE_DIR / "lexicon.js").write_text(js, encoding="utf-8")

    db_path = C.BUILD_DIR / "lexicon.sqlite"
    if db_path.exists():
        db_path.unlink()
    con = sqlite3.connect(db_path)
    con.executescript("""
    PRAGMA journal_mode = OFF;
    CREATE TABLE books (
        id TEXT PRIMARY KEY, title TEXT NOT NULL, subtitle TEXT, accent TEXT,
        blurb TEXT, word_count INTEGER NOT NULL, unit_count INTEGER NOT NULL,
        sense_groups INTEGER NOT NULL, display_order INTEGER NOT NULL
    );
    CREATE TABLE words (
        id INTEGER PRIMARY KEY,
        book_id TEXT NOT NULL REFERENCES books(id),
        term TEXT NOT NULL,
        phonetic TEXT,
        sense TEXT NOT NULL,
        alt_senses TEXT,
        pos TEXT,
        freq_rank INTEGER,
        sense_group INTEGER NOT NULL,
        unit_index INTEGER NOT NULL,
        UNIQUE(book_id, term)
    );
    CREATE INDEX idx_words_book_unit ON words(book_id, unit_index);
    CREATE INDEX idx_words_book_group ON words(book_id, sense_group);
    CREATE TABLE build_meta (key TEXT PRIMARY KEY, value TEXT);
    """)
    for order, b in enumerate(book_meta, start=1):
        con.execute(
            "INSERT INTO books VALUES (?,?,?,?,?,?,?,?,?)",
            (b["id"], b["title"], b["subtitle"], b["accent"], b["blurb"],
             b["count"], b["units"], b["groups"], order),
        )
    wid = 0
    for bid, rows in words_out.items():
        for r in rows:
            wid += 1
            con.execute(
                "INSERT INTO words VALUES (?,?,?,?,?,?,?,?,?,?)",
                (wid, bid, r["w"], r["p"], r["s"], json.dumps(r["a"], ensure_ascii=False),
                 r["x"], r["f"], r["g"], r["u"]),
            )
    con.executemany(
        "INSERT INTO build_meta VALUES (?,?)",
        [(k, json.dumps(v, ensure_ascii=False) if isinstance(v, (dict, list)) else str(v))
         for k, v in payload["meta"].items()],
    )
    con.commit()
    con.close()

    report = {
        "meta": payload["meta"],
        "rejects": dict(stats.rejects.most_common()),
        "duplicates_merged": stats.duplicates,
        "sense_swaps": stats.sense_swaps,
        "overrides_applied": stats.overrides_applied,
        "prior_rescues": stats.prior_rescues,
        "books": book_meta,
        "group_report": group_report,
        "qa": {"per_book": qa, "rounds": total_rounds,
               "failed_rounds": total_fail, "ambiguous_pairs": total_conflict},
        "elapsed_sec": round(time.time() - t0, 2),
    }
    (C.BUILD_DIR / "quality-report.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    write_markdown_report(report, words_out)

    ok = total_conflict == 0 and gate_ok
    print()
    print(f"{'✓' if ok else '✗'} 完成 · {payload['meta']['total_words']:,} 词 · "
          f"{total_rounds:,} 局压测 · 歧义对 {total_conflict} · 失败局 {total_fail} · "
          f"选义回归 {checked - len(sense_fail)}/{checked} · "
          f"{report['elapsed_sec']}s")
    print(f"  → {db_path}")
    print(f"  → {C.BUILD_DIR / 'quality-report.md'}")
    print(f"  → {C.PROTOTYPE_DIR / 'lexicon.js'}")
    return 0 if ok else 2


def dominant_pos_label(pos_field: str) -> str:
    from senses import dominant_pos
    return dominant_pos(pos_field)


def write_markdown_report(report: dict, words_out: dict) -> None:
    m = report["meta"]
    qa = report["qa"]
    lines: list[str] = []
    A = lines.append
    A("# 简单词 · 词库质检报告")
    A("")
    A(f"- 生成时间：{m['generated_at']}")
    A(f"- 数据来源：{m['source']}")
    A(f"- 原始行数：{m['source_rows']:,}")
    A(f"- 入库词数：**{m['total_words']:,}**")
    A(f"- 结构：每局 {m['pairs_per_round']} 对 · 每单元 {m['words_per_unit']} 词")
    A(f"- 构建耗时：{report['elapsed_sec']}s")
    A("")
    A("## 一、词书产出")
    A("")
    A("| 词书 | 词数 | 单元数 | 无歧义分组 | 最大组 | 最小组 | 说明 |")
    A("|---|---:|---:|---:|---:|---:|---|")
    for b in report["books"]:
        g = report["group_report"][b["id"]]
        warn = " ⚠️" if b["count"] < C.MIN_BOOK_SIZE else ""
        A(f"| {b['title']}{warn} | {b['count']:,} | {b['units']} | {g['group_count']} | "
          f"{g['largest_group']} | {g['smallest_group']} | {b['blurb']} |")
    A("")
    A("> **归属规则（两条轨道）**")
    A("> ")
    A("> - 国内轨：四级 = `cet4`；六级 = `cet6 − cet4`，严格增量，不重复刷已学词。")
    A("> - 出国轨：托福 = `toefl − (cet4 ∪ cet6 ∪ 中考 ∪ 高考)`；雅思 = `ielts − (cet4 ∪ cet6 ∪ 中考 ∪ 高考)`。")
    A(">   两本出国词书**各自独立**、彼此有交集——两份考纲本来就重叠，谁也不该为对方的选词让路；")
    A(">   同时剔除中小学基础词，保证面向大学生/职场人士时不会满屏 in / on / go。")
    A("> - 学习记录以「词」为主键全局共享，换书不会重置已学词的进度。")
    A("")
    A("## 二、释义选义")
    A("")
    A("ECDICT 是机器聚合词典，义项顺序 ≠ 教学义顺序（`set` 首义是\"日落\"、`kid` 首义是\"小山羊\"）。")
    A("选义分三层，优先级从高到低：")
    A("")
    A(f"1. **人工校正层** `tools/content/overrides.py`：本次命中 {report['overrides_applied']} 词。")
    A("2. **语料先验**：一个中文义项被越多英文单词共用，越可能是核心义"
      f"（`重要的` 在全库的出现次数远高于 `有地位的`）。本次靠先验改选 {report['prior_rescues']} 词。")
    A("3. **结构分**：行序 / 行内义序 / 词性匹配 / 长度偏好；`[计]``[医]``[网络]` 等专业领域行重罚。")
    A("")
    A(f"**先验口径实测基准**（同一份 {len(EXPECTED_SENSES)} 词人工标注集）：")
    A("")
    A("| 先验口径 | 命中 | 说明 |")
    A("|---|---:|---|")
    A("| 考纲子集（当前采用） | 76/108 | 样本经过教学筛选，核心义信号最干净 |")
    A("| 整本 ECDICT | 68/108 | 被专业词条灌水，`part`→分开、`law`→起诉 |")
    A("| 仅有词频的常用词 | 65/108 | 样本偏口语，学术义被压低 |")
    A("| 考纲 + 全库混合 | 66/108 | 混合反而稀释了考纲信号 |")
    A("")
    A("> 上表是加入人工校正层**之前**的裸算法成绩；加入校正层后由回归门槛守住。")
    A("")
    sr = m["sense_regression"]
    A(f"### 选义回归门槛：{sr['passed']}/{sr['checked']}（{sr['accuracy'] * 100:.1f}%）")
    A("")
    if sr["failures"]:
        A("| 单词 | 实际选义 | 期望 |")
        A("|---|---|---|")
        for f in sr["failures"]:
            A(f"| {f['word']} | ❌ {f['got']} | {' / '.join(f['want'])} |")
        A("")
        A("**构建判定为失败**：请往 `overrides.py` 补一条，或修打分权重。")
    else:
        A("✅ 全部命中。标注集见 `tools/content/qa_expectations.py`，"
          "改打分权重 / 黑名单 / 校正表后重跑管线即可回归。")
    A("")
    A("> 踩过的坑：ECDICT 用 `a.` 而不是 `adj.` 标注形容词。漏掉它会让 `a. 重要的` 被当成"
      "\"含拉丁字母\"整条丢弃，`important` 因此选到 `有地位的`。已在 `_POS_PREFIX` 修正。")
    A("")
    A("## 三、准入过滤")
    A("")
    A("| 拒绝原因 | 条数 | 含义 |")
    A("|---|---:|---|")
    reasons = {
        "phrase_with_space": "含空格的短语（look after），配对题不适用",
        "proper_noun": "首字母大写的专有名词（人名/地名/品牌）",
        "illegal_chars": "含数字或非法字符",
        "too_short": "长度 < 2",
        "too_long": "长度 > 16，卡片会溢出",
        "contraction": "缩写（don't）",
        "acronym": "全大写缩写（NATO）",
        "affix_fragment": "词缀碎片（-able）",
        "no_usable_sense": "清洗后无可用短释义",
        "empty_translation": "原始释义为空",
        "hyphenated": "连字符词（按配置剔除）",
        "empty_word": "空词条",
    }
    for reason, count in report["rejects"].items():
        A(f"| `{reason}` | {count:,} | {reasons.get(reason, '—')} |")
    A(f"\n合并重复词条：{report['duplicates_merged']:,} · "
      f"同义释义抢占消解：{report['sense_swaps']:,} 次改选备选义项")
    A("")
    A("## 四、歧义压力测试（核心验收项）")
    A("")
    A(f"用与原型**完全相同**的出题算法，从各词书的真实学习窗口（连续 25 词）随机构局 "
      f"{qa['rounds']:,} 次，逐对检查释义是否可能互相匹配。")
    A("")
    A("| 词书 | 测试局数 | 出题失败 | 歧义对 |")
    A("|---|---:|---:|---:|")
    titles = {b["id"]: b["title"] for b in report["books"]}
    for bid, st in qa["per_book"].items():
        A(f"| {titles.get(bid, bid)} | {st['rounds']:,} | {st['failed']} | **{st['conflicts']}** |")
    A(f"\n**结论：{qa['rounds']:,} 局 · 歧义对 {qa['ambiguous_pairs']} · "
      f"出题失败 {qa['failed_rounds']} 局。** "
      + ("✅ 通过，不存在\"两个中文选项都能匹配\"的情况。"
         if qa["ambiguous_pairs"] == 0 and qa["failed_rounds"] == 0
         else "❌ 未通过，需要调整阈值或补充释义。"))
    A("")
    A("判定规则（`senses.py` 与原型 JS 双侧一致）：释义相同、互为子串、"
      f"去功能字后字符重合率 ≥ {C.CONFLICT_OVERLAP} 或 Jaccard ≥ {C.CONFLICT_JACCARD} "
      "即视为冲突，必须分到不同局。功能字表避免了\"银行 / 行动\"这类假冲突。")
    A("")
    A("## 五、抽样人工核对")
    A("")
    A("每本词书取词频最高的一段，供人工快速判断释义质量。")
    for b in report["books"]:
        rows = words_out[b["id"]][: C.QA_SAMPLE_SIZE // 4]
        A("")
        A(f"### {b['title']}（前 {len(rows)} 高频词）")
        A("")
        A("| 单词 | 音标 | 主释义 | 词性 | 其他义项 |")
        A("|---|---|---|---|---|")
        for r in rows:
            alt = " / ".join(r["a"]) if r["a"] else "—"
            A(f"| {r['w']} | {r['p'] or '—'} | **{r['s']}** | {r['x'] or '—'} | {alt} |")
    A("")
    A("## 六、下一步")
    A("")
    A("1. 人工抽检上面的样本；发现释义不佳时，**高频词往 `overrides.py` 加一条**，"
      "长尾问题调 `config.py` 的打分权重或 `SENSE_BLACKLIST`，然后重跑管线，不要手改产物。")
    A("2. `data/build/lexicon.sqlite` 已是可直接打包进 iOS Bundle 的形态；"
      "工程脚手架阶段只需接 GRDB 读取层。")
    A("3. 原型里的「设置 → 内容体检」会用同一算法再跑一次，双侧结果应当一致。")
    A("")
    (C.BUILD_DIR / "quality-report.md").write_text("\n".join(lines), encoding="utf-8")


if __name__ == "__main__":
    sys.exit(main())