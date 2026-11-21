/**
 * 从 prototype/index.html 里**原样抽取**纯引擎函数，放进 vm 沙箱。
 *
 * 为什么不手抄一份：手抄就会飘。一致性夹具的全部价值在于
 * 「Swift 对照的是原型真正在跑的那段代码」，所以这里只做文本抽取，不做任何改写。
 *
 * 被 export_parity.mjs（导出夹具）和 probe_rounds.mjs（开局歧义探针）共用。
 */
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

export const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
export const PROTO = path.join(ROOT, 'prototype/index.html');
export const LEXJSON = path.join(ROOT, 'data/build/lexicon.json');

/**
 * 字符串/注释感知的括号扫描。找到 `function name(...){...}` 或
 * `const name = ...;` 的完整文本，原样返回。
 */
export function extractDecl(src, name) {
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
      // 只在花括号闭合到 0 时收尾：默认参数 `opts={}` 的括号不能误判为函数体结束
      if (isFn && bodyStarted && depth === 0 && ch === '}') return src.slice(start, i);
      continue;
    }
    if (ch === ';' && depth === 0 && !isFn) return src.slice(start, i + 1);
    i++;
  }
  throw new Error(`声明未闭合：${name}`);
}

export const NEEDED = [
  'keyOf', 'STOP_CHARS', 'OVERLAP_T', 'contentChars', '_ccCache', 'cc', 'sensesConflict',
  'makeRound', 'shuffle', 'DECAY', 'MIN', 'newCard', 'retrievability', 'schedule', 'clamp',
  'dueWords', 'newWords', 'masteredCount', 'learnedCount', 'remainingNew', 'remainingRev',
  'SESSION_WORDS', 'FREE_ROUNDS', 'sessionPlan', 'buildSession', 'dayKey', 'today',
];

/** 可选注入：repairRound 之类的补丁函数不存在时不报错。 */
export const OPTIONAL = ['repairRound'];

export function buildEngine({ optional = true } = {}) {
  const html = fs.readFileSync(PROTO, 'utf8');
  const decls = NEEDED.map(n => extractDecl(html, n));
  if (optional) {
    for (const n of OPTIONAL) {
      try { decls.push(extractDecl(html, n)); } catch { /* 还没打补丁，跳过 */ }
    }
  }
  const tail = `
let S = null, LEX = null, __now = 0;
const __RealDate = Date;
class __FixedDate extends __RealDate {
  constructor(...a){ if (a.length === 0) super(__now); else super(...a); }
  static now(){ return __now; }
}
Date = __FixedDate;
function __set(s, lex, now){ S = s; LEX = lex; __now = now; }
function __build(book, opts){ return buildSession(book, opts); }
({
  sensesConflict, contentChars, cc, makeRound, shuffle, newCard, retrievability, schedule, clamp,
  dueWords, newWords, learnedCount, masteredCount, remainingNew, remainingRev,
  sessionPlan, buildSession, keyOf, dayKey, today, __set, __build,
  get S(){ return S; }, get LEX(){ return LEX; }
})
`;
  const sandbox = { Math, Set, Map, Object, Array, JSON, Number, String, Boolean, Date, console, isNaN, parseFloat, parseInt };
  vm.createContext(sandbox);
  return vm.runInContext(decls.join('\n') + '\n' + tail, sandbox, { filename: 'prototype-engine.js' });
}

export function loadLexicon() {
  return JSON.parse(fs.readFileSync(LEXJSON, 'utf8'));
}

/** SplitMix64，与 Swift 的 SeededRandom 同族，保证探针可复现。 */
export function rng(seed) {
  let s = BigInt(seed) & 0xFFFFFFFFFFFFFFFFn;
  const next = () => {
    s = (s + 0x9E3779B97F4A7C15n) & 0xFFFFFFFFFFFFFFFFn;
    let z = s;
    z = ((z ^ (z >> 30n)) * 0xBF58476D1CE4E5B9n) & 0xFFFFFFFFFFFFFFFFn;
    z = ((z ^ (z >> 27n)) * 0x94D049BB133111EBn) & 0xFFFFFFFFFFFFFFFFn;
    return z ^ (z >> 31n);
  };
  const unit = () => Number(next() >> 11n) / 9007199254740992;
  return { unit, int: (n) => Math.floor(unit() * n), pick: (a) => a[Math.floor(unit() * a.length)] };
}