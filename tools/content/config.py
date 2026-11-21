"""
简单词 · 内容管线配置
=====================
所有可调参数集中在这里。改这里 → 重跑 build_lexicon.py → 词库与原型同步更新。

数据来源：ECDICT (MIT License) https://github.com/skywind3000/ECDICT
"""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RAW_CSV = ROOT / "data" / "raw" / "ecdict.csv"
BUILD_DIR = ROOT / "data" / "build"
PROTOTYPE_DIR = ROOT / "prototype"

# ---------------------------------------------------------------- 词书定义
# 归属规则（两条并行轨道，不是四级梯子）：
#   四级 = cet4
#   六级 = cet6 − cet4
#   托福 = toefl − (cet4 ∪ cet6 ∪ zk ∪ gk)
#   雅思 = ielts − (cet4 ∪ cet6 ∪ zk ∪ gk)
# 国内轨道（四级→六级）严格增量不重复；出国轨道（托福/雅思）各自独立，
# 因为两份考纲本身就大量重叠，谁也不该为对方的选词让路。
# 学习记录以「词」为主键全局共享，换书不会重置已学词的进度。
# exclude_tags：命中这些标签的词一律不进本书（剔除中小学基础词）。
BOOKS = [
    {
        "id": "cet4",
        "title": "四级",
        "subtitle": "CET-4 核心",
        "tag": "cet4",
        "exclude_tags": [],
        "exclude_books": [],
        "display_order": 1,
        "accent": "#4F7CFF",
        "blurb": "大学英语四级考纲词，按真实语料词频排序，先学最常用的。",
    },
    {
        "id": "cet6",
        "title": "六级",
        "subtitle": "CET-6 进阶",
        "tag": "cet6",
        "exclude_tags": [],
        "exclude_books": ["cet4"],
        "display_order": 2,
        "accent": "#7C5CFF",
        "blurb": "已剔除四级词，只保留六级新增词，不做重复劳动。",
    },
    {
        "id": "toefl",
        "title": "托福",
        "subtitle": "TOEFL 学术",
        "tag": "toefl",
        "exclude_tags": ["zk", "gk"],
        "exclude_books": ["cet4", "cet6"],
        "display_order": 3,
        "accent": "#FF7A45",
        "blurb": "剔除四六级与中小学基础词，聚焦学术讲座与学科阅读。",
    },
    {
        "id": "ielts",
        "title": "雅思",
        "subtitle": "IELTS 通用",
        "tag": "ielts",
        "exclude_tags": ["zk", "gk"],
        "exclude_books": ["cet4", "cet6"],
        "display_order": 4,
        "accent": "#00C2A8",
        "blurb": "剔除四六级与中小学基础词，覆盖学术与生活双场景。",
    },
]

# ---------------------------------------------------------------- 词条准入
MIN_WORD_LEN = 2
MAX_WORD_LEN = 16
ALLOW_HYPHEN = True          # well-being 这类连字符词保留
ALLOW_APOSTROPHE = False     # don't 这类缩写不进词书
REJECT_PHRASES = True        # 含空格 = 短语，配对题不适用

# 首字母大写默认视为专有名词剔除，白名单例外（月份/星期是真实考点）
CAPITALIZED_WHITELIST = {
    "january", "february", "march", "april", "may", "june", "july",
    "august", "september", "october", "november", "december",
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
}

# ---------------------------------------------------------------- 释义清洗
MIN_SENSE_LEN = 1            # 允许"手/给/力"这类单字核心义，但要扣分
MAX_SENSE_LEN = 10           # 超过 10 个汉字的释义不适合做配对卡
PREFER_SENSE_LEN = (2, 6)    # 这个长度区间加分
MAX_ALT_SENSES = 2           # 词卡详情页展示的"其他义项"数量

# 选义打分（分数越高越可能被选为主释义）
SCORE_BASE = 100.0
SCORE_LINE_PENALTY = 6.0     # 每靠后一行
SCORE_ATOM_PENALTY = 2.5     # 同行内每靠后一个义项
SCORE_JUNK_PENALTY = 60.0    # [计]/[医]/[网络] 等专业领域行
SCORE_POS_BONUS = 14.0       # 行词性与语料主导词性一致
SCORE_LEN_BONUS = 10.0       # 长度落在 PREFER_SENSE_LEN
SCORE_LONG_PENALTY = 8.0     # 过长
SCORE_SINGLE_PENALTY = 7.0   # 单字释义（信息量低，但核心义常常就是单字）
SCORE_SHORT_ADJ_PENALTY = 12.0  # "金的/电的/针的"这类两字"X的"，优先让位给"金色的/电动的"
SCORE_PRIOR_WEIGHT = 7.0     # × log1p(该释义在全库出现次数)
SCORE_PRIOR_CAP = 30.0       # 语料先验加分上限

# 语料先验：一个中文义项被越多英文单词共用，它就越可能是"核心义"。
# 这条先验能自动把 important 从"有地位的"拉回"重要的"、
# 把 kid 从"小山羊"拉回"小孩"，覆盖人工校正表之外的长尾。
USE_CORPUS_PRIOR = True
# "exam" = 只用考纲词子集统计先验（**实测最优**，见下方基准）
# "all"  = 扫描整本 ECDICT（77 万行）统计先验
# 基准（108 词人工标注集，见 qa_expectations.py）：
#   exam only 76/108 • all only 68/108 • common only 65/108 • exam+all 66/108
# 全库先验会被大量专业词条灌水，把 part 推向"分开"、law 推向"起诉"。
# 考纲子集本身就是教学筛选过的样本，先验质量更高。
PRIOR_SCOPE = "exam"

# 选义回归门槛：人工标注集必须全对，否则构建失败。
# 改打分权重 / 加黑名单后如果掉点，说明动到了核心义，必须修好再提交。
SENSE_REGRESSION_GATE = 1.0

# 释义黑名单：这些泛化释义无法构成有效配对
SENSE_BLACKLIST = {
    "某物", "某人", "一种", "若干", "等等", "之类", "什么", " thing",
    "表示", "用于", "同上", "见上", "的意思", "之意", "等", "诸如此类",
}

# 相似度计算时忽略的"功能字"——避免"银行/行动"因为共享"行"被误判为冲突，
# 同时保留"批准/准许"这类真冲突。
SENSE_STOP_CHARS = set("的一了是不在有和与或之人其某等者性化用于以所有为被把将对从向到上下中内外个种些这那也就都很更最而及并即如使让把使们子儿头")

# 冲突判定阈值（保守 = 宁可多分组，不可有歧义）
CONFLICT_OVERLAP = 0.5       # |A∩B| / min(|A|,|B|)
CONFLICT_JACCARD = 0.34      # |A∩B| / |A∪B|
CONFLICT_CONTAINMENT = True  # 一个释义是另一个的子串 → 直接冲突

# ---------------------------------------------------------------- 学习结构
WORDS_PER_UNIT = 20          # 一个单元 20 词 = 4 局配对
PAIRS_PER_ROUND = 5          # 一局 5 对（多邻国 Match 的成熟参数）

# ---------------------------------------------------------------- 质检
QA_RANDOM_ROUNDS = 20000     # 随机构局压力测试次数
QA_SAMPLE_SIZE = 40          # 报告里抽样展示的词条数
MIN_BOOK_SIZE = 300          # 词书低于此值告警