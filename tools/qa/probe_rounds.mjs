#!/usr/bin/env node
/**
 * 开局歧义探针。
 *
 * 内容体检（runQA / ContentAudit）只压 `makeRound(25 词窗口)`，那条路径几乎必成功。
 * 但真正开局走的是 `buildSession`：它从「到期 + 新词」队列里切局，
 * 剩余词凑不出 5 个两两不冲突时会**兜底硬塞** `rest.slice(0,5)` —— 歧义就这么上屏了。
 *
 * 本探针在真实词库 + 各种学习进度下跑完整开局，逐局检查同屏歧义与局数承诺。
 * 用法：node tools/qa/probe_rounds.mjs [场景数]
 */
import { buildEngine, loadLexicon, rng } from './engine_extract.mjs';

const E = buildEngine();
const lex = loadLexicon();
const MIN = 60000, DAY = 86400000;
const NOW = Date.UTC(2026, 10, 17, 9, 30, 0);
const r = rng(20261117);

const SCENARIOS = [
  { name: 'fresh', learned: 0, n: 0, rv: 0, unit: null, free: false },
  { name: 'partial', learned: 60, n: 4, rv: 10, unit: null, free: false },
  { name: 'daily-done', learned: 200, n: 10, rv: 40, unit: null, free: false },
  { name: 'overdue', learned: 400, n: 0, rv: 0, unit: null, free: false },
  { name: 'free', learned: 120, n: 10, rv: 40, unit: null, free: true },
  { name: 'unit-first', learned: 0, n: 0, rv: 0, unit: 0, free: false },
  { name: 'unit-mid', learned: 250, n: 3, rv: 12, unit: 7, free: false },
  { name: 'unit-last', learned: Infinity, n: 10, rv: 40, unit: -1, free: false },
  { name: 'tiny-quota', learned: 80, n: 0, rv: 0, unit: null, free: false, dailyNew: 5, dailyReview: 10 },
];

const per = {};
let total = 0, badRounds = 0, badPairs = 0, promiseBreak = 0, sizeBreak = 0;
const samples = [];
const repeats = Number(process.argv[2] || 40);

for (const book of lex.books) {
  const rows = lex.words[book.id];
  for (const sc of SCENARIOS) {
    for (let rep = 0; rep < repeats; rep++) {
      const cards = {};
      const learned = Math.min(sc.learned === Infinity ? rows.length : sc.learned, rows.length);
      // 每轮随机挑「已学」的词，覆盖不同队列形态
      const idxs = [...rows.keys()];
      for (let i = idxs.length - 1; i > 0; i--) { const j = r.int(i + 1); [idxs[i], idxs[j]] = [idxs[j], idxs[i]]; }
      for (const i of idxs.slice(0, learned)) {
        cards[E.keyOf(book.id, rows[i].w)] = {
          st: r.pick([0, 1, 2, 3]), s: r.pick([0.25, 0.4, 0.9, 2.6, 5.2, 8, 15, 30, 90]),
          d: 1 + r.int(10),
          due: NOW + r.pick([-30 * DAY, -7 * DAY, -DAY, -MIN, 0, MIN, DAY, 7 * DAY, 30 * DAY]),
          reps: 1 + r.int(8), lapses: r.int(4), last: NOW - r.int(20) * DAY, seen: NOW - 40 * DAY,
        };
      }
      const S = {
        settings: { accent: 'en-US', tapToSpeak: true, rate: 0.85, sound: true,
                    dailyNew: sc.dailyNew ?? 10, dailyReview: sc.dailyReview ?? 40, voice: {} },
        activeBook: book.id, cards, logs: [], starred: {},
        streak: { count: 0, best: 0, lastDay: null }, daily: {},
      };
      E.__set(S, { books: lex.books, words: lex.words }, NOW);
      S.daily[E.dayKey()] = { n: sc.n, r: sc.rv, rounds: 0, ok: 0, all: 0, ms: 0 };
      const unit = sc.unit === -1 ? book.units - 1 : sc.unit;
      const opts = unit == null ? { free: sc.free } : { unit, free: sc.free };

      const plan = E.sessionPlan(book.id, opts);
      const built = E.__build(book.id, opts);
      const key = `${book.id}/${sc.name}`;
      const p = per[key] || (per[key] = { sessions: 0, badRounds: 0, badPairs: 0, promiseBreak: 0 });
      p.sessions++; total++;

      if (built.rounds.length !== plan.rounds) { p.promiseBreak++; promiseBreak++; }
      for (const round of built.rounds) {
        if (round.length !== 5) sizeBreak++;
        let bad = 0;
        for (let a = 0; a < round.length; a++)
          for (let b = a + 1; b < round.length; b++)
            if (E.sensesConflict(round[a].s, round[b].s)) bad++;
        if (bad) {
          p.badRounds++; badRounds++; p.badPairs += bad; badPairs += bad;
          if (samples.length < 8) {
            samples.push(`${key} 第 ${built.rounds.indexOf(round) + 1} 局：` +
              round.map(w => `${w.w}=${w.s}`).join(' / '));
          }
        }
      }
    }
  }
}

console.log(`开局探针：${total} 次完整开局（${lex.books.length} 本 × ${SCENARIOS.length} 场景 × ${repeats} 轮）`);
console.log(`  歧义局 ${badRounds} · 歧义对 ${badPairs} · 局数承诺不符 ${promiseBreak} · 非 5 对局 ${sizeBreak}`);
for (const [k, p] of Object.entries(per)) {
  if (p.badRounds || p.promiseBreak) console.log(`  ❌ ${k}: 歧义局 ${p.badRounds}/${p.sessions} · 承诺不符 ${p.promiseBreak}`);
}
if (samples.length) { console.log('样本：'); samples.forEach(s => console.log('  ' + s)); }
const pass = badRounds === 0 && promiseBreak === 0 && sizeBreak === 0;
console.log(pass ? '✅ 通过' : '❌ 未通过');
process.exitCode = pass ? 0 : 2;