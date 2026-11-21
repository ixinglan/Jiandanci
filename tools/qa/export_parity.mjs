#!/usr/bin/env node
/**
 * 跨语言一致性夹具导出器。
 *
 * 同一套算法现在有三份实现：Python 管线（tools/content/senses.py）、
 * 原型 JS（prototype/index.html）、iOS Swift（ios/Jiandanci/Engine）。
 * 三份必须逐条一致，否则「原型里能玩」不等于「App 里能玩」。
 *
 * 本脚本从原型里**原样抽出**纯函数（不手抄、不改写），在 vm 沙箱里跑，
 * 再请 Python 当第二裁判，产出 Swift 测试直接消费的 JSON 夹具：
 *
 *   sense_conflict.json     释义冲突判定（JS + Python 双裁判）
 *   fsrs_trajectories.json  FSRS-lite 完整轨迹（含 retrievability）
 *   session_plans.json      学习计划（首页承诺 = 实发局数）
 *
 * 用法：node tools/qa/export_parity.mjs
 * 零依赖，只用 Node 标准库 + 系统 python3。
 */
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const OUT = path.join(ROOT, 'ios/JiandanciTests/Fixtures');
const PROTO = path.join(ROOT, 'prototype/index.html');
const LEXJSON = path.join(ROOT, 'data/build/lexicon.json');

/* ------------------------------------------------------------------ *
 * 1. 从原型源码里原样抽出声明
 * ------------------------------------------------------------------ */

/**
 * 字符串/注释感知的括号扫描。找到 `function name(...){...}` 或
 * `const name = ...;` 的完整文本，原样返回——绝不重新实现一遍。
 */
function extractDecl(src, name) {
  const patterns = [
    `function ${name}(`, `function ${name} (`,
    `const ${name}=`, `const ${name} =`,
    `let ${name}=`, `let ${name} =`,
  ];
  let start = -1;
  for (const p of patterns) {
    const i = src.indexOf(p);
    if (i >= 0 && (start < 0 || i < start)) start = i;
  }
  if (start < 0) throw new Error(`原型里找不到声明：${name}`);
  const isFn = src.startsWith('function', start);
  let i = start, depth = 0, bodyStarted = false;
  while (i < src.length) {
    const ch = src[i];
    if (ch === '/' && src[i + 1] === '/') { const n = src.indexOf('\n', i); if (n < 0) break; i = n + 1; continue; }
    if (ch === '/' && src[i + 1] === '*') { const e = src.indexOf('*/', i); i = e < 0 ? src.length : e + 2; continue; }
    if (ch === '"' || ch === "'" || ch === '`') {
      const q = ch; i++;
      while (i < src.length) {
        if (src[i] === '\\') { i += 2; continue; }
        if (src[i] === q) { i++; break; }
        i++;
      }
      continue;
    }
    if (ch === '{' || ch === '(' || ch === '[') { depth++; if (ch === '{') bodyStarted = true; i++; continue; }
    if (ch === '}' || ch === ')' || ch === ']') {
      depth--; i++;
      // 只在花括号闭合到 0 时收尾：默认参数 `opts={}` 里的括号不能误判为函数体结束
      if (isFn && bodyStarted && depth === 0 && ch === '}') return src.slice(start, i);
      continue;
    }
    if (ch === ';' && depth === 0 && !isFn) return src.slice(start, i + 1);
    i++;
  }
  throw new Error(`声明未闭合：${name}`);
}

const NEEDED = [
  'keyOf', 'STOP_CHARS', 'OVERLAP_T', 'contentChars', '_ccCache', 'cc', 'sensesConflict',
  'makeRound', 'shuffle', 'DECAY', 'MIN', 'newCard', 'retrievability', 'schedule', 'clamp',
  'dueWords', 'newWords', 'masteredCount', 'learnedCount', 'remainingNew', 'remainingRev',
  'SESSION_WORDS', 'FREE_ROUNDS', 'sessionPlan', 'dayKey', 'today',
];

function buildEngine() {
  const html = fs.readFileSync(PROTO, 'utf8');
  const decls = NEEDED.map(n => extractDecl(html, n));
  const tail = `
let S = null, LEX = null, __now = 0;
const __RealDate = Date;
class __FixedDate extends __RealDate {
  constructor(...a){ if (a.length === 0) super(__now); else super(...a); }
  static now(){ return __now; }
}
Date = __FixedDate;
function __set(s, lex, now){ S = s; LEX = lex; __now = now; }
({
  sensesConflict, contentChars, cc, makeRound, shuffle, newCard, retrievability, schedule, clamp,
  dueWords, newWords, learnedCount, masteredCount, remainingNew, remainingRev,
  sessionPlan, keyOf, dayKey, today, __set,
  get S(){ return S; }, get LEX(){ return LEX; }
})
`;
  const sandbox = { Math, Set, Map, Object, Array, JSON, Number, String, Boolean, Date, console, isNaN, parseFloat, parseInt };
  vm.createContext(sandbox);
  return vm.runInContext(decls.join('\n') + '\n' + tail, sandbox, { filename: 'prototype-engine.js' });
}

/* ------------------------------------------------------------------ *
 * 2. 可复现随机
 * ------------------------------------------------------------------ */
function rng(seed) {
  let s = BigInt(seed) & 0xFFFFFFFFFFFFFFFFn;
  const next = () => {
    s = (s + 0x9E3779B97F4A7C15n) & 0xFFFFFFFFFFFFFFFFn;
    let z = s;
    z = ((z ^ (z >> 30n)) * 0xBF58476D1CE4E5B9n) & 0xFFFFFFFFFFFFFFFFn;
    z = ((z ^ (z >> 27n)) * 0x94D049BB133111EBn) & 0xFFFFFFFFFFFFFFFFn;
    return z ^ (z >> 31n);
  };
  return {
    unit: () => Number(next() >> 11n) / 9007199254740992,
    int: (n) => Math.floor(Number(next() >> 11n) / 9007199254740992 * n),
    pick: (a) => a[Math.floor(Number(next() >> 11n) / 9007199254740992 * a.length)],
  };
}

/* ------------------------------------------------------------------ *
 * 3. 释义冲突夹具
 * ------------------------------------------------------------------ */
const EDGE_CASES = [
  ['', ''], ['', '状态'], ['状态', ''], ['状态', '状态'], ['状态', '状态栏'],
  ['银行', '行动'], ['的', '的行动'], ['的', '是'], ['的的的', '是是是'],
  ['重要', '重要的'], ['地区', '地方的'], ['团队', '队伍'], ['邮递员', '快递员'],
  ['重要的', '重大的'], ['状态', '情形'], ['情形', '状况'], ['方法', '方式'],
  ['学习', '学生'], ['学生', '老师'], ['苹果', '苹果公司'], ['一', '二'],
  ['的', '银行'], ['行动', '的'], ['化', '性化'], ['性', '化'],
  ['上升', '上涨'], ['下降', '下跌'], ['开始', '结束'], ['增加', '减少'],
  ['国家', '家乡'], ['家乡', '故乡'], ['故乡', '国家'], ['工作', '工厂'],
];

function buildSensePairs(lex, E) {
  const r = rng(20261117);
  const seen = new Set();
  const pairs = [];
  const add = (a, b) => {
    const k = a <= b ? `${a}\u0000${b}` : `${b}\u0000${a}`;
    if (seen.has(k)) return;
    seen.add(k);
    pairs.push({ a, b });
  };
  for (const [a, b] of EDGE_CASES) add(a, b);

  for (const book of lex.books) {
    const rows = lex.words[book.id];
    const senses = [...new Set(rows.map(w => w.s))];
    const byGroup = new Map();
    for (const w of rows) {
      if (!byGroup.has(w.g)) byGroup.set(w.g, new Set());
      byGroup.get(w.g).add(w.s);
    }
    const groups = [...byGroup.values()].map(s => [...s]);

    // 同组内：管线保证两两不冲突，这是最重要的一批断言
    for (const g of groups) {
      const sample = g.slice(0, 12);
      for (let i = 0; i < sample.length; i++)
        for (let j = i + 1; j < sample.length; j++) add(sample[i], sample[j]);
    }
    // 跨组：绝大多数应当冲突
    for (const g of groups) {
      const left = g.slice(0, 6);
      for (const a of left)
        for (let k = 0; k < 6; k++) add(a, r.pick(senses));
    }
    // 全书随机
    for (let k = 0; k < 1500; k++) add(r.pick(senses), r.pick(senses));
  }

  const js = pairs.map(p => ({ ...p, js: !!E.sensesConflict(p.a, p.b) }));
  // Python 第二裁判
  const pyOut = JSON.parse(execFileSync('python3', [path.join(ROOT, 'tools/qa/parity_senses.py')], {
    input: JSON.stringify({ pairs: js.map(({ a, b }) => ({ a, b })) }),
    maxBuffer: 256 * 1024 * 1024,
    encoding: 'utf8',
  }));
  if (pyOut.pairs.length !== js.length) throw new Error('Python 裁判返回数量不符');
  const disagreements = [];
  js.forEach((p, i) => {
    p.py = pyOut.pairs[i].py;
    if (p.js !== p.py) disagreements.push(p);
  });
  return { pairs: js, disagreements };
}

/* ------------------------------------------------------------------ *
 * 4. FSRS 轨迹夹具
 * ------------------------------------------------------------------ */
function buildFSRS(E) {
  const r = rng(88117);
  const MIN = 60000, DAY = 86400000;
  const cases = [];
  const T0 = Date.UTC(2026, 10, 17, 8, 0, 0);
  for (let c = 0; c < 240; c++) {
    // 一半从全新卡开始，一半从「已经复习过若干次」的卡开始
    let card = E.newCard();
    const start = { ...card };   // 轨迹起点必须是热身之前的那张全新卡
    let now = T0 + r.int(30) * DAY;
    const warm = r.int(6);
    const steps = [];
    for (let i = 0; i < warm; i++) {
      const rating = 1 + r.int(4);
      const before = { ...card };
      const R = E.retrievability(card, now);
      card = E.schedule(card, rating, now);
      steps.push({ rating, now, before, retrievability: R, out: { ...card } });
      now += r.pick([2 * MIN, 6 * MIN, DAY, 3 * DAY, 7 * DAY, 21 * DAY]);
    }
    const n = 8 + r.int(9);
    for (let i = 0; i < n; i++) {
      const rating = 1 + r.int(4);
      const before = { ...card };
      const R = E.retrievability(card, now);
      card = E.schedule(card, rating, now);
      steps.push({ rating, now, before, retrievability: R, out: { ...card } });
      // 间隔覆盖：提前复习、准点、严重逾期
      now += r.pick([0, MIN, 2 * MIN, 6 * MIN, DAY, 2 * DAY, 7 * DAY, 30 * DAY, 200 * DAY]);
    }
    cases.push({ id: `fsrs-${c}`, start, steps });
  }
  return cases;
}

/* ------------------------------------------------------------------ *
 * 5. 学习计划夹具
 * ------------------------------------------------------------------ */
function buildPlans(lex, E) {
  const r = rng(424242);
  const MIN = 60000, DAY = 86400000;
  const NOW = Date.UTC(2026, 10, 17, 9, 30, 0);
  const cases = [];
  let id = 0;

  const makeCard = (rows, i, now) => {
    const w = rows[i];
    const reps = 1 + r.int(8);
    const st = r.pick([0, 1, 2, 3]);
    const s = r.pick([0.25, 0.4, 0.9, 2.6, 5.2, 8, 15, 30, 90]);
    const due = now + r.pick([-30 * DAY, -7 * DAY, -DAY, -MIN, 0, MIN, DAY, 7 * DAY, 30 * DAY]);
    return { st, s, d: 1 + r.int(10), due, reps, lapses: r.int(4), last: now - r.int(20) * DAY, seen: now - 40 * DAY };
  };

  for (const book of lex.books) {
    const rows = lex.words[book.id];
    const scenarios = [
      { name: 'fresh', learned: 0, n: 0, rv: 0, unit: null, free: false },
      { name: 'partial', learned: 60, n: 4, rv: 10, unit: null, free: false },
      { name: 'daily-done', learned: 200, n: 10, rv: 40, unit: null, free: false },
      { name: 'overdue', learned: 400, n: 0, rv: 0, unit: null, free: false },
      { name: 'free', learned: 120, n: 10, rv: 40, unit: null, free: true },
      { name: 'unit-first', learned: 0, n: 0, rv: 0, unit: 0, free: false },
      { name: 'unit-mid', learned: 250, n: 3, rv: 12, unit: 7, free: false },
      { name: 'unit-last', learned: rows.length, n: 10, rv: 40, unit: book.units - 1, free: false },
      { name: 'unit-done', learned: rows.length, n: 10, rv: 40, unit: 3, free: false },
      { name: 'tiny-quota', learned: 80, n: 0, rv: 0, unit: null, free: false, dailyNew: 5, dailyReview: 10 },
    ];
    for (const sc of scenarios) {
      const cards = {};
      for (let i = 0; i < Math.min(sc.learned, rows.length); i++) {
        cards[E.keyOf(book.id, rows[i].w)] = makeCard(rows, i, NOW);
      }
      const dailyNew = sc.dailyNew ?? 10, dailyReview = sc.dailyReview ?? 40;
      const S = {
        settings: { accent: 'en-US', tapToSpeak: true, rate: 0.85, sound: true, dailyNew, dailyReview, voice: {} },
        activeBook: book.id, cards, logs: [], starred: {},
        streak: { count: 0, best: 0, lastDay: null }, daily: {},
      };
      E.__set(S, { books: lex.books, words: lex.words }, NOW);
      const day = E.dayKey();
      S.daily[day] = { n: sc.n, r: sc.rv, rounds: 0, ok: 0, all: 0, ms: 0 };
      const opts = sc.unit == null ? { free: sc.free } : { unit: sc.unit, free: sc.free };
      const plan = E.sessionPlan(book.id, opts);
      // 夹具只带计划真正读到的字段，避免把整本词书的卡片塞进测试包
      const compact = {};
      for (const [k, c] of Object.entries(cards)) compact[k] = { due: c.due, reps: c.reps, st: c.st };
      cases.push({
        id: `plan-${id++}`, book: book.id, name: sc.name, unit: sc.unit, free: sc.free,
        now: NOW, dailyNew, dailyReview, todayNew: sc.n, todayReview: sc.rv,
        cards: compact,
        expect: {
          cap: plan.cap, free: plan.free, rounds: plan.rounds,
          learned: E.learnedCount(book.id), mastered: E.masteredCount(book.id),
          pool: plan.pool.map(p => ({ term: p.w.w, kind: p.kind })),
        },
      });
    }
  }
  return cases;
}

/* ------------------------------------------------------------------ *
 * main
 * ------------------------------------------------------------------ */
function main() {
  const lex = JSON.parse(fs.readFileSync(LEXJSON, 'utf8'));
  const E = buildEngine();
  fs.mkdirSync(OUT, { recursive: true });

  const t0 = Date.now();
  const sense = buildSensePairs(lex, E);
  const fsrs = buildFSRS(E);
  const plans = buildPlans(lex, E);

  const write = (name, obj) => {
    const p = path.join(OUT, name);
    fs.writeFileSync(p, JSON.stringify(obj));
    return { file: name, bytes: fs.statSync(p).size };
  };

  const files = [
    write('lexicon_order.json', {
      generator: 'tools/qa/export_parity.mjs',
      note: '钉死词序：Swift 从 sqlite 读出来的顺序必须与管线产物逐条一致',
      books: lex.books.map(b => ({
        id: b.id, title: b.title, count: b.count, units: b.units, groups: b.groups,
        terms: lex.words[b.id].map(w => w.w),
        unitsOf: lex.words[b.id].map(w => w.u),
        senses: lex.words[b.id].map(w => w.s),
      })),
    }),
    write('sense_conflict.json', {
      generator: 'tools/qa/export_parity.mjs',
      rule: '相同 / 互为子串 / 去功能字后重合率>=0.5 或 Jaccard>=0.34',
      count: sense.pairs.length,
      pairs: sense.pairs,
    }),
    write('fsrs_trajectories.json', {
      generator: 'tools/qa/export_parity.mjs',
      params: { decay: -0.5, factor: 19 / 81, targetRetention: 0.9 },
      count: fsrs.length, cases: fsrs,
    }),
    write('session_plans.json', {
      generator: 'tools/qa/export_parity.mjs',
      count: plans.length, cases: plans,
    }),
  ];

  const manifest = {
    generatedAt: new Date().toISOString(),
    source: 'prototype/index.html (原样抽取) + tools/content/senses.py',
    sensePairs: sense.pairs.length,
    senseDisagreements: sense.disagreements.length,
    fsrsCases: fsrs.length,
    fsrsSteps: fsrs.reduce((a, c) => a + c.steps.length, 0),
    planCases: plans.length,
    files,
    ms: Date.now() - t0,
  };
  fs.writeFileSync(path.join(OUT, 'manifest.json'), JSON.stringify(manifest, null, 2));

  console.log(`释义判定 ${sense.pairs.length} 对 · JS/Python 分歧 ${sense.disagreements.length}`);
  if (sense.disagreements.length) {
    console.log('⚠️ 分歧样本（前 20）：');
    for (const d of sense.disagreements.slice(0, 20)) console.log(`  "${d.a}" vs "${d.b}" → JS=${d.js} PY=${d.py}`);
  }
  console.log(`FSRS ${fsrs.length} 条轨迹 / ${manifest.fsrsSteps} 步`);
  console.log(`学习计划 ${plans.length} 个场景`);
  for (const f of files) console.log(`  ${f.file}  ${(f.bytes / 1024).toFixed(0)} KB`);
  console.log(`耗时 ${manifest.ms} ms → ${path.relative(ROOT, OUT)}`);
  // 分歧不阻断导出（Swift 侧会逐条断言并暴露），但退出码要让人看见
  process.exitCode = sense.disagreements.length ? 2 : 0;
}

main();