"""
简单词 · 释义清洗与歧义判定
==========================
本模块是配对题的内容地基。两个职责：

1. normalize_senses(): 把 ECDICT 的多义项堆叠文本压成一个"短、单义、无歧义"的主释义。
2. senses_conflict():  判断两个释义能否同屏出现。

⚠️ senses_conflict / content_chars / _overlap 三个函数的逻辑必须与
   prototype/index.html 里的同名 JS 实现保持一致。任何一侧改动都要同步，
   否则原型里的"内容体检"会与管线报告不一致。
"""

from __future__ import annotations

import math
import re
from dataclasses import dataclass, field

import config as C

# ------------------------------------------------------------------ 正则
_DOMAIN = re.compile(r"\[[^\]]{0,24}\]|【[^】]{0,24}】|〔[^〕]{0,24}〕")
_PAREN = re.compile(r"[（(][^）)]{0,30}[）)]")
# ⚠️ ECDICT 用 "a." 表示形容词（不是 adj.），漏了它会把"重要的"整条判成含拉丁字母而丢弃。
_POS_PREFIX = re.compile(
    r"^\s*(?:adj|adv|abbr|art|aux|conj|prep|pron|num|interj|int|vi|vt|vbl|v|n|pl|suf|pref|comb|modal|neg|def|indef|ad|av|a)\.\s*",
    re.I,
)
_POS_LOOSE = re.compile(r"^\s*(?:the\s+)?(?:复数|单数|过去式|过去分词|现在分词|第三人称单数|比较级|最高级)\s*[:：]?\s*")
_SPLIT = re.compile(r"[；;，,、/｜|]|(?:\s+或\s+)|(?:\s+和\s+)")
_CJK = re.compile(r"[一-鿿]")
_LATIN = re.compile(r"[A-Za-z]")
_DIGIT = re.compile(r"[0-9]")
_TRAIL_PUNCT = "。．.!！?？:：;；,，、…·\"'“”‘’ \t"
# ⚠️ 只剥符号，绝不剥汉字。早期版本把"的地得之其等"也放进来，
#    结果 地方的→方的、得到→到、等待→待、其他→他，全库污染。
_LEAD_JUNK = "～~-=→·▲● \t"

# 任何以 [域] / 【域】 开头的行都是专业领域释义或网络释义，
# 对"大学生/职场人日常记单词"来说是噪声，一律重罚。
_JUNK_LINE = re.compile(
    r"^\s*(?:\[[^\]]{0,24}\]|【[^】]{0,24}】|〔[^〕]{0,24}〕|网络释义|词形变化|复数形式)"
)


@dataclass
class SenseCandidate:
    text: str
    score: float
    line_index: int
    pos: str = ""


@dataclass
class CleanResult:
    primary: str = ""
    alternatives: list[str] = field(default_factory=list)
    rejected_reason: str = ""


# ------------------------------------------------------------------ 工具
def dominant_pos(pos_field: str) -> str:
    """ECDICT 的 pos 形如 'n:46/vt:54'，取占比最高的词性。"""
    if not pos_field:
        return ""
    best, best_pct = "", -1
    for chunk in pos_field.split("/"):
        if ":" not in chunk:
            continue
        name, _, pct = chunk.partition(":")
        try:
            value = int(pct)
        except ValueError:
            continue
        if value > best_pct:
            best, best_pct = name.strip().lower(), value
    return best


def _clean_atom(atom: str) -> str:
    atom = _DOMAIN.sub("", atom)
    atom = _PAREN.sub("", atom)
    atom = atom.replace(" ", " ").strip()
    atom = atom.strip(_TRAIL_PUNCT).strip()
    atom = atom.lstrip(_LEAD_JUNK).strip()
    atom = re.sub(r"\s+", "", atom)
    return atom


def _acceptable(atom: str) -> bool:
    if not atom:
        return False
    if len(atom) < C.MIN_SENSE_LEN or len(atom) > C.MAX_SENSE_LEN:
        return False
    if atom in C.SENSE_BLACKLIST:
        return False
    if _LATIN.search(atom) or _DIGIT.search(atom):
        return False
    if not _CJK.search(atom):
        return False
    if any(ch in atom for ch in "…~～*<>{}[]【】()（）.．・+"):
        return False
    # 全由功能字组成的释义没有信息量
    if all(ch in C.SENSE_STOP_CHARS for ch in atom):
        return False
    return True


def prior_votes(translation: str) -> set[str]:
    """
    轻量版：只吐出这条释义里可用的义项文本集合，用于全库统计语料先验。
    跳过专业领域行（[计]/[医]/…），它们不该给"核心义"投票。
    比 sense_candidates 快得多，因为不构造对象、不算分。
    """
    if not translation:
        return set()
    out: set[str] = set()
    raw = translation.replace("\\n", "\n").replace("\\r", "").replace("\\t", " ")
    for line in raw.split("\n"):
        line = line.strip()
        if not line or _JUNK_LINE.match(line):
            continue
        stripped = _POS_LOOSE.sub("", _POS_PREFIX.sub("", line))
        stripped = _DOMAIN.sub("", stripped)
        for atom in _SPLIT.split(stripped):
            text = _clean_atom(atom)
            if _acceptable(text):
                out.add(text)
    return out


def sense_candidates(translation: str, pos_field: str = "") -> list[SenseCandidate]:
    """把多义项文本拆成带"结构分"的候选义项（不含语料先验，先验需要全库统计）。"""
    if not translation:
        return []

    raw = translation.replace("\\n", "\n").replace("\\r", "").replace("\\t", " ")
    lines = [ln.strip() for ln in raw.split("\n") if ln.strip()]
    if not lines:
        return []

    dom = dominant_pos(pos_field)
    candidates: list[SenseCandidate] = []

    for li, line in enumerate(lines):
        junk_line = bool(_JUNK_LINE.match(line))
        line_pos = ""
        m = _POS_PREFIX.match(line)
        if m:
            line_pos = m.group(0).strip().rstrip(".").lower()
        stripped = _POS_LOOSE.sub("", _POS_PREFIX.sub("", line))
        stripped = _DOMAIN.sub("", stripped)

        for ai, atom in enumerate(_SPLIT.split(stripped)):
            text = _clean_atom(atom)
            if not _acceptable(text):
                continue
            score = C.SCORE_BASE
            score -= li * C.SCORE_LINE_PENALTY
            score -= ai * C.SCORE_ATOM_PENALTY
            if junk_line:
                score -= C.SCORE_JUNK_PENALTY
            if dom and line_pos and _pos_matches(dom, line_pos):
                score += C.SCORE_POS_BONUS
            lo, hi = C.PREFER_SENSE_LEN
            if lo <= len(text) <= hi:
                score += C.SCORE_LEN_BONUS
            elif len(text) > 8:
                score -= C.SCORE_LONG_PENALTY
            if len(text) == 1:
                score -= C.SCORE_SINGLE_PENALTY
            if len(text) == 2 and text.endswith("的"):
                score -= C.SCORE_SHORT_ADJ_PENALTY
            if text.endswith("的") and 3 <= len(text) <= 5:
                score += 2.0                  # 形容词释义保留"的"更自然
            candidates.append(SenseCandidate(text, score, li, line_pos))
    return candidates


def _pos_matches(dom: str, line_pos: str) -> bool:
    verb = {"v", "vi", "vt", "vbl", "aux", "modal"}
    adj = {"a", "adj", "ad"}
    adv = {"adv", "av"}
    noun = {"n", "pl"}
    if dom == line_pos:
        return True
    for family in (verb, adj, adv, noun):
        if dom in family and line_pos in family:
            return True
    return False


def choose_sense(
    candidates: list[SenseCandidate],
    prior: dict[str, int] | None = None,
    override: str = "",
) -> CleanResult:
    """结构分 + 语料先验 → 主释义 + 备选义项。人工校正优先级最高。"""
    if not candidates:
        return CleanResult(rejected_reason="no_usable_sense")

    scored: list[tuple[float, SenseCandidate]] = []
    for cand in candidates:
        bonus = 0.0
        if prior:
            n = prior.get(cand.text, 0)
            if n:
                bonus = min(C.SCORE_PRIOR_CAP, C.SCORE_PRIOR_WEIGHT * math.log1p(n))
        scored.append((cand.score + bonus, cand))
    scored.sort(key=lambda t: (-t[0], t[1].line_index, len(t[1].text)))

    ordered: list[str] = []
    for _, cand in scored:
        if cand.text not in ordered:
            ordered.append(cand.text)

    if override:
        primary = override
        alts = [s for s in ordered if s != primary and not senses_conflict(s, primary)]
        return CleanResult(primary=primary, alternatives=alts[: C.MAX_ALT_SENSES])

    return CleanResult(primary=ordered[0], alternatives=ordered[1 : 1 + C.MAX_ALT_SENSES])


def normalize_senses(
    translation: str,
    pos_field: str = "",
    prior: dict[str, int] | None = None,
    override: str = "",
) -> CleanResult:
    """多义项文本 → 主释义 + 备选义项。"""
    if not translation:
        return CleanResult(rejected_reason="empty_translation")
    return choose_sense(sense_candidates(translation, pos_field), prior, override)


# ------------------------------------------------------------------ 歧义判定
def content_chars(sense: str) -> frozenset[str]:
    """去掉功能字后的字符集合。JS 侧必须一致。"""
    return frozenset(ch for ch in sense if ch not in C.SENSE_STOP_CHARS)


def senses_conflict(a: str, b: str) -> bool:
    """两个释义能否同屏？True = 冲突，必须分到不同局。"""
    if not a or not b:
        return True
    if a == b:
        return True
    if C.CONFLICT_CONTAINMENT and (a in b or b in a):
        return True
    ca, cb = content_chars(a), content_chars(b)
    if not ca or not cb:
        # 退化情况：全功能字，用原串比较
        ca, cb = frozenset(a), frozenset(b)
    inter = len(ca & cb)
    if inter == 0:
        return False
    union = len(ca | cb)
    if inter / min(len(ca), len(cb)) >= C.CONFLICT_OVERLAP:
        return True
    if inter / union >= C.CONFLICT_JACCARD:
        return True
    return False


def build_conflict_groups(senses: list[str]) -> tuple[list[int], int]:
    """
    Welsh–Powell 贪心着色：把冲突的词分到不同组，同组内保证两两不冲突。
    返回 (每个词的组号, 组数)。组号仅作为出题时的候选分桶提示，
    真正的保证来自出题器里的两两校验（双保险）。
    """
    n = len(senses)
    chars = [content_chars(s) or frozenset(s) for s in senses]

    # 倒排索引：只有共享至少一个内容字的词对才可能冲突（子串关系必然共享字符），
    # 把 O(n²) 的全量比较降到实际候选量级。
    postings: dict[str, list[int]] = {}
    for i, cs in enumerate(chars):
        for ch in cs:
            postings.setdefault(ch, []).append(i)

    adj: list[set[int]] = [set() for _ in range(n)]
    for i in range(n):
        seen: set[int] = set()
        for ch in chars[i]:
            for j in postings[ch]:
                if j > i and j not in seen:
                    seen.add(j)
        for j in seen:
            if senses_conflict(senses[i], senses[j]):
                adj[i].add(j)
                adj[j].add(i)

    order = sorted(range(n), key=lambda i: -len(adj[i]))
    group_of = [-1] * n
    members: list[set[int]] = []
    for i in order:
        placed = False
        for gi, bucket in enumerate(members):
            if not (adj[i] & bucket):
                bucket.add(i)
                group_of[i] = gi
                placed = True
                break
        if not placed:
            members.append({i})
            group_of[i] = len(members) - 1
    return group_of, len(members)