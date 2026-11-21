/**
 * 简单词 · 原型运行时验收
 * ======================
 *   node tools/qa/prototype.test.mjs
 *
 * 用 Playwright 驱动真实 Chromium，跑完整交互闭环并截图。
 * 覆盖：加载 / 出题无歧义 / 正确配对 / 答错惩罚 / 连击 / 三局结算 /
 *       换书 / 单元开练 / 词卡详情 / 设置 / 内容体检 / 导出 / 重置 /
 *       重复 replay 稳定性 / 桌面与移动两套视口 / 溢出与遮挡检查。
 *
 * 产物：tools/qa/shots/*.png、tools/qa/report.json
 * 退出码 0 = 全部通过。
 */
import { createRequire } from 'node:module';
import { execSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);

/** 复用系统里已装好的 Playwright，不在项目里装依赖、不污染工程。 */
function loadChromium() {
  const roots = [process.cwd()];
  try { roots.push(execSync('npm root -g', { encoding: 'utf8' }).trim()); } catch {}
  const candidates = ['playwright', 'playwright-core',
    '@playwright/cli/node_modules/playwright', '@playwright/cli/node_modules/playwright-core'];
  for (const c of candidates) {
    try { return require(require.resolve(c, { paths: roots })).chromium; } catch {}
  }
  throw new Error('找不到 Playwright。请先全局安装 @playwright/cli 或 playwright，再跑本脚本。');
}
const chromium = loadChromium();

/** 优先用机器上已有的浏览器，避免脚本触发任何下载/安装。 */
function findBrowser() {
  const cache = resolve(process.env.HOME || '', 'Library/Caches/ms-playwright');
  const opts = [
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    '/Applications/Chromium.app/Contents/MacOS/Chromium',
  ];
  try {
    for (const d of readdirSync(cache).sort().reverse()) {
      opts.push(resolve(cache, d, 'chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing'));
      opts.push(resolve(cache, d, 'chrome-headless-shell-mac-arm64/chrome-headless-shell'));
      opts.push(resolve(cache, d, 'chrome-mac/Chromium.app/Contents/MacOS/Chromium'));
    }
  } catch {}
  return opts.find(p => existsSync(p));
}

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(HERE, '../..');
const SHOTS = resolve(HERE, 'shots');
mkdirSync(SHOTS, { recursive: true });

const URL = 'file://' + resolve(ROOT, 'prototype/index.html');
const results = [];
const errors = [];
let page, browser;

function check(name, ok, detail = '') {
  results.push({ name, ok: !!ok, detail });
  console.log(`${ok ? '✓' : '✗'} ${name}${detail ? '  — ' + detail : ''}`);
}
/** 每张截图前先验一次"机身没被焦点滚走、关闭的抽屉没泄漏"。
 *  曾经真实发生过：.screen 用 overflow:hidden 仍是可滚动容器，
 *  抽屉按钮一拿焦点就把整个机身内容顶上去，截出来是半屏错位。 */
const shot = async (n) => {
  const drift = await page.evaluate(() => {
    const s = document.querySelector('.screen');
    const hidden = [...document.querySelectorAll('.sheet:not(.show)')];
    return {
      top: s.scrollTop, left: s.scrollLeft,
      leaky: hidden.filter(x => getComputedStyle(x).visibility !== 'hidden' || !x.hasAttribute('inert')).length,
    };
  });
  check(`[${n}] 机身未位移 · 关闭的抽屉不可见不可聚焦`,
    drift.top === 0 && drift.left === 0 && drift.leaky === 0, JSON.stringify(drift));
  await page.screenshot({ path: resolve(SHOTS, n + '.png') });
};
const wait = (ms) => page.waitForTimeout(ms);

/** 读当前局的牌面 */
const board = () => page.evaluate(() => {
  const rd = (sel) => [...document.querySelectorAll(sel)]
    .filter(b => !b.classList.contains('matched'))
    .map(b => ({ w: b.dataset.w, t: b.textContent.trim() }));
  return { en: rd('#col-en .pcard'), zh: rd('#col-zh .pcard') };
});
const screenName = () => page.evaluate(() => window.__JD.state().screen);

/** 监听真实 speak() 调用：不依赖声卡，也能验「用了哪个音色、什么音高」。 */
const installSpeechSpy = () => page.evaluate(() => {
  window.__spoken = window.__spoken || [];
  if (!('speechSynthesis' in window)) return;
  const s = window.speechSynthesis;
  if (s.__spied) return;
  const orig = s.speak.bind(s);
  s.speak = (u) => {
    window.__spoken.push({ text: u.text, voice: u.voice ? u.voice.name : null,
      uri: u.voice ? u.voice.voiceURI : null, lang: u.lang, rate: u.rate, pitch: u.pitch, volume: u.volume });
    return orig(u);
  };
  s.__spied = true;
});
const drainSpoken = () => page.evaluate(() => { const a = (window.__spoken || []).slice(); window.__spoken = []; return a; });

async function clickPair(enWord, zhWord) {
  await page.click(`#col-en .pcard[data-w="${enWord}"]`);
  await page.click(`#col-zh .pcard[data-w="${zhWord}"]`);
}

/** 把当前局全部配对正确；optionallyWrong 会先故意错一次 */
async function solveRound({ wrongFirst = false } = {}) {
  if (wrongFirst) {
    const b = await board();
    if (b.en.length >= 2) {
      await clickPair(b.en[0].w, b.en[1].w);   // 左 0 配右 1 → 必错
      await wait(520);
    }
  }
  for (let guard = 0; guard < 12; guard++) {
    const b = await board();
    if (!b.en.length) return;
    await clickPair(b.en[0].w, b.en[0].w);
    await wait(400);
  }
}

/** 检查横向溢出 / 元素被裁切 */
const overflowAudit = () => page.evaluate(() => {
  const bad = [];
  const de = document.documentElement;
  if (de.scrollWidth > de.clientWidth + 1) bad.push(`document 横向溢出 ${de.scrollWidth}>${de.clientWidth}`);
  document.querySelectorAll('.sc.active *').forEach(el => {
    const cs = getComputedStyle(el);
    if (cs.display === 'none' || cs.visibility === 'hidden') return;
    if (el.scrollWidth > el.clientWidth + 2 && cs.overflowX === 'visible' && el.clientWidth > 0) {
      bad.push(`${el.tagName}.${el.className} 内容溢出 ${el.scrollWidth}>${el.clientWidth}`);
    }
  });
  return bad;
});

async function main() {
  const exe = findBrowser();
  console.log('浏览器：' + (exe || 'playwright 默认'));
  browser = await chromium.launch(exe ? { executablePath: exe } : {});
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 });
  page = await ctx.newPage();
  page.on('console', m => { if (m.type() === 'error') errors.push('console: ' + m.text()); });
  page.on('pageerror', e => errors.push('pageerror: ' + e.message));

  await page.goto(URL);
  await wait(700);
  await installSpeechSpy();
  const spokenLog = [];
  await wait(1400);
  const coldStart = await page.evaluate(() => ({ n: window.__JD.Speech.voices.length, loaded: window.__JD.Speech.loaded }));
  check('冷启动无需用户操作即拿到音色列表', coldStart.n > 0, JSON.stringify(coldStart));

  // ---------------------------------------------------------------- 加载
  const meta = await page.evaluate(() => ({
    lex: !!window.LEXICON,
    jd: !!window.__JD,
    books: window.LEXICON?.books.map(b => [b.id, b.count]) ?? [],
    words: window.LEXICON?.meta.total_words,
    qa: window.LEXICON?.meta.qa?.ambiguous_pairs,
    railWords: document.querySelector('#rs-words').textContent,
    railQa: document.querySelector('#rs-qa').textContent,
    railSource: document.querySelector('#rs-source').textContent,
    screen: window.__JD.state().screen,
  }));
  check('真实词库加载（非 fallback）', meta.lex && meta.words > 5000, `${meta.words} 词`);
  check('四本词书且只有四本', meta.books.length === 4, JSON.stringify(meta.books));
  check('侧栏统计接上管线数字', meta.railWords !== '—' && meta.railQa === '0',
    `词 ${meta.railWords} / 歧义 ${meta.railQa}`);
  check('首屏落在今日', meta.screen === 'home');
  check('ECDICT 署名可见', /ECDICT/.test(meta.railSource));
  await shot('01-desktop-home');
  check('今日页无溢出', (await overflowAudit()).length === 0, (await overflowAudit()).join('; '));
  const shellFit = await page.evaluate(() => {
    const d = document.querySelector('.device').getBoundingClientRect();
    const t = document.querySelector('#tabbar').getBoundingClientRect();
    return { devBottom: Math.round(d.bottom), tabBottom: Math.round(t.bottom),
      vh: innerHeight, tabH: Math.round(t.height), devW: Math.round(d.width), devH: Math.round(d.height) };
  });
  check('机身与底部 Tab 完整落在视口内', shellFit.devBottom <= shellFit.vh && shellFit.tabBottom <= shellFit.vh && shellFit.tabH > 40,
    JSON.stringify(shellFit));
  const railScroll = await page.evaluate(async () => {
    const r = document.querySelector('.rail');
    const scrollable = r.scrollHeight > r.clientHeight + 4;
    const hintOn = r.classList.contains('more');
    r.scrollTop = r.scrollHeight;
    await new Promise(res => setTimeout(res, 120));
    const hintOff = !r.classList.contains('more');
    const attribVisible = document.querySelector('.attrib').getBoundingClientRect().bottom <= r.getBoundingClientRect().bottom + 2;
    r.scrollTop = 0;
    await new Promise(res => setTimeout(res, 120));
    return { scrollable, hintOn, hintOff, attribVisible, backOn: r.classList.contains('more') };
  });
  check('侧栏自滚且给出"下面还有"提示，滚到底自动收起',
    !railScroll.scrollable || (railScroll.hintOn && railScroll.hintOff && railScroll.attribVisible && railScroll.backOn),
    JSON.stringify(railScroll));

  // ------------------------------------------------- 完整每日任务（局数由计划决定）
  // 首页承诺几局，就必须真的发几局。这条是回归闸门，别再写死 3 局 / 15 词。
  const plan = await page.evaluate(() => {
    const sub = document.querySelector('#cta-sub').textContent;
    const m = sub.match(/(\d+)\s*局配对\s*·\s*(\d+)\s*词/);
    const st = window.__JD.S();
    return { sub, rounds: m ? +m[1] : 0, words: m ? +m[2] : 0, dailyNew: st.settings.dailyNew };
  });
  check('首页 CTA 写明了局数与词数', plan.rounds > 0 && plan.words > 0, plan.sub);
  await page.click('#btn-start');
  await wait(600);
  check('进入配对局', await screenName() === 'match');
  const actual = await page.evaluate(() => {
    const s = window.__JD.state().session;
    return { rounds: s.rounds.length, words: s.rounds.reduce((n, r) => n + r.length, 0) };
  });
  check('实际局数 = 首页承诺局数', actual.rounds === plan.rounds,
    `承诺 ${plan.rounds} 局 / 实发 ${actual.rounds} 局`);
  check('实际词数 = 首页承诺词数', actual.words === plan.words,
    `承诺 ${plan.words} 词 / 实发 ${actual.words} 词`);
  let b = await board();
  check('左 5 张词卡 / 右 5 张释义卡', b.en.length === 5 && b.zh.length === 5,
    `${b.en.length}/${b.zh.length}`);
  const dupe = await page.evaluate(() => {
    const st = window.__JD.state().session;
    const r = st.rounds[st.idx];
    const s = r.map(x => x.s);
    let bad = 0;
    for (let i = 0; i < s.length; i++) for (let j = i + 1; j < s.length; j++)
      if (window.__JD.sensesConflict(s[i], s[j])) bad++;
    return { bad, senses: s, words: r.map(x => x.w) };
  });
  check('同屏释义两两不冲突', dupe.bad === 0, dupe.senses.join(' / '));
  const shuffled = await page.evaluate(async () => {
    // 两列各自独立洗牌，5 张牌偶然同序的概率是 1/120，所以连开 6 局取样
    let differs = 0, sameSet = true;
    const orders = new Set();
    for (let i = 0; i < 6; i++) {
      window.__JD.startSession({});
      await new Promise(r => setTimeout(r, 80));
      const en = [...document.querySelectorAll('#col-en .pcard')].map(x => x.dataset.w);
      const zh = [...document.querySelectorAll('#col-zh .pcard')].map(x => x.dataset.w);
      if (en.slice().sort().join() !== zh.slice().sort().join()) sameSet = false;
      if (en.join() !== zh.join()) differs++;
      orders.add(zh.join());
    }
    return { differs, sameSet, orders: orders.size };
  });
  check('左右两列是同一批词的两种排列', shuffled.sameSet);
  check('右列顺序真的被打乱', shuffled.differs >= 4 && shuffled.orders >= 4, JSON.stringify(shuffled));
  await page.evaluate(() => window.__JD.startSession({}));
  await wait(450);
  b = await board();
  await shot('02-match-round1');
  check('配对页无溢出', (await overflowAudit()).length === 0, (await overflowAudit()).join('; '));
  const boardFit = await page.evaluate(() => {
    const sc = document.querySelector('.sc[data-screen="match"]');
    const f = document.querySelector('.match-foot').getBoundingClientRect();
    const cards = [...document.querySelectorAll('.pcard')].map(c => Math.round(c.getBoundingClientRect().height));
    return { scroll: sc.scrollHeight - sc.clientHeight, footBottom: Math.round(f.bottom),
      scBottom: Math.round(sc.getBoundingClientRect().bottom), min: Math.min(...cards), max: Math.max(...cards) };
  });
  check('配对页无需滚动即可看到跳过按钮', boardFit.scroll <= 1 && boardFit.footBottom <= boardFit.scBottom + 1,
    JSON.stringify(boardFit));
  check('卡片高度弹性填满棋盘', boardFit.min >= 64 && boardFit.max <= 96, `${boardFit.min}–${boardFit.max}px`);

  // 点卡即发音
  await page.click(`#col-en .pcard[data-w="${b.en[0].w}"]`);
  await wait(120);
  const speaking = await page.evaluate(() =>
    !!document.querySelector('#col-en .pcard.speaking, #col-en .pcard.sel'));
  check('点词卡即选中并进入朗读态', speaking);
  await wait(160);
  const firstTap = await page.evaluate(() => (window.__spoken || []).filter(x => x.volume > 0).slice(-1)[0] || null);
  check('首次点卡真的出声且用的是自然音色', await page.evaluate(v => {
    if (!v || !v.voice) return false;
    const sp = window.__JD.Speech;
    const hit = sp.voices.find(x => x.name === v.voice);
    return !!hit && !sp.isNovelty(hit) && v.pitch === 1;
  }, firstTap), JSON.stringify(firstTap));
  await page.keyboard.press('Escape');   // 不应误退出整局
  await wait(150);

  // 答错路径
  const before = await page.evaluate(() => {
    const s = window.__JD.state().session; return { combo: s.combo, all: s.all, wrong: Object.keys(s.wrong).length };
  });
  await clickPair(b.en[0].w, b.en[1].w);
  await wait(120);
  const badFlash = await page.evaluate(() => !!document.querySelector('.pcard.bad'));
  await wait(520);
  const after = await page.evaluate(() => {
    const s = window.__JD.state().session;
    return { combo: s.combo, all: s.all, wrong: Object.values(s.wrong).filter(v => typeof v === 'number').length,
      cards: Object.keys(window.__JD.S().cards).length,
      hearts: document.body.innerHTML.includes('heart') };
  });
  check('答错有红色反馈', badFlash);
  check('答错断连击', after.combo === 0);
  check('答错计入尝试但不扣任何生命值', after.all === before.all + 1 && !after.hearts);
  check('答错不提前写学习记录', after.cards === 0, `${after.cards} 张卡`);
  await shot('03-match-wrong');

  // 连击 + 走完计划里的每一局
  await solveRound();
  await wait(1000);
  check('第一局结束进入第二局', await page.evaluate(() => window.__JD.state().session?.idx === 1));
  const combo = await page.evaluate(() => window.__JD.state().session.combo);
  check('连击累计', combo >= 4, `combo=${combo}`);
  await shot('04-match-round2');
  for (let i = 1; i < plan.rounds; i++) {
    if (await screenName() !== 'match') break;
    await solveRound();
    await wait(i === plan.rounds - 1 ? 1400 : 1000);
  }
  check('走完计划局数后进入结算', await screenName() === 'result', await screenName());
  const res = await page.evaluate(() => ({
    learned: +document.querySelector('#res-learned').textContent,
    acc: document.querySelector('#res-acc').textContent,
    combo: +document.querySelector('#res-combo').textContent,
    rows: document.querySelectorAll('#res-list .wrow').length,
    srs: document.querySelector('#res-srs').textContent,
    cards: Object.keys(window.__JD.S().cards).length,
    ratings: window.__JD.state().lastResult.ratings,
  }));
  check('结算词数 = 计划词数', res.learned === plan.words, `${res.learned} / 计划 ${plan.words}`);
  check('结算列表逐词可点', res.rows === plan.words, `${res.rows} 行`);
  check('FSRS 排期文案有真实数字', /\d/.test(res.srs));
  check('学习记录已落库', res.cards === plan.words, `${res.cards} 张卡`);
  const rvals = Object.values(res.ratings);
  check('答错的词拿到 Again/模糊评级', rvals.some(v => v <= 2), JSON.stringify(rvals.slice(0, 6)));
  check('首次答对的词不再一律判秒答', rvals.some(v => v === 3) || rvals.some(v => v === 4));
  await shot('05-result');
  check('结算页无溢出', (await overflowAudit()).length === 0, (await overflowAudit()).join('; '));

  // ---------------------------------------------------------------- 复习队列
  await page.click('#btn-home');
  await wait(400);
  const home = await page.evaluate(() => ({
    today: +document.querySelector('#m-today').textContent,
    total: +document.querySelector('#m-total').textContent,
    mastered: document.querySelector('#hero-mastered').textContent,
    rev: +document.querySelector('#q-rev-n').textContent,
    streak: +document.querySelector('#streak-n').textContent,
  }));
  check('今日统计回写', home.today === plan.words && home.total === plan.words, JSON.stringify(home));
  check('连胜点亮', home.streak >= 1);
  await shot('06-home-after');

  // ---------------------------------------------------------------- 词书 / 单元
  await page.click('#tabbar button[data-go="books"]');
  await wait(400);
  const bookCards = await page.evaluate(() => document.querySelectorAll('#book-list .book-card').length);
  check('词书页四张卡', bookCards === 4);
  await shot('07-books');
  await page.click('#book-list .book-card:nth-child(3)');   // 托福
  await wait(450);
  check('进入词书详情', await screenName() === 'book');
  const bd = await page.evaluate(() => ({
    book: window.__JD.S().activeBook,
    units: document.querySelectorAll('#unit-grid .unit').length,
    title: document.querySelector('#tb-title').textContent,
  }));
  check('切换到托福', bd.book === 'toefl' && bd.title === '托福', JSON.stringify(bd));
  check('单元网格渲染全部单元（不截断）', bd.units === 170, `${bd.units} 单元`);
  await shot('08-book-detail');
  check('词书详情无溢出', (await overflowAudit()).length === 0, (await overflowAudit()).join('; '));
  await page.click('#unit-grid .unit:nth-child(2)');
  await wait(600);
  check('从单元直接开练', await screenName() === 'match');
  const unitWords = await page.evaluate(() => {
    const st = window.__JD.state().session;
    return { book: st.book, n: st.rounds.length, first: st.rounds[0].map(x => x.w) };
  });
  check('单元局用的是该单元的词', unitWords.book === 'toefl' && unitWords.n >= 1, JSON.stringify(unitWords));
  await shot('09-unit-match');
  await page.click('#btn-skip');
  await wait(900);
  check('跳过本局可用', ['match', 'result'].includes(await screenName()));
  await page.click('#btn-exit');
  await wait(700);
  if (await screenName() === 'result') { await page.click('#btn-home'); await wait(400); }
  check('退出本局回到今日', await screenName() === 'home');

  // ---------------------------------------------------------------- 词卡详情
  await page.evaluate(() => window.__JD.go('progress'));
  await wait(400);
  await shot('10-progress');
  const prog = await page.evaluate(() => ({
    total: +document.querySelector('#p-total').textContent,
    heat: document.querySelectorAll('#heat i').length,
    dist: document.querySelectorAll('#dist .drow, #dist > *').length,
  }));
  check('进度页有真实数据', prog.total >= plan.words && prog.heat === 7, JSON.stringify(prog));
  check('进度页无溢出', (await overflowAudit()).length === 0, (await overflowAudit()).join('; '));

  await page.evaluate(() => {
    const k = Object.keys(window.__JD.S().cards)[0];
    document.querySelector('#rail-jump [data-act="card"]').click();
    return k;
  });
  await wait(500);
  const sheet = await page.evaluate(() => {
    const s = document.querySelector('#sheet-word');
    return { open: s.classList.contains('show'), text: s.textContent.slice(0, 160),
      speak: s.querySelectorAll('[data-speak]').length };
  });
  check('词卡详情抽屉打开', sheet.open, sheet.text.replace(/\s+/g, ' '));
  check('词卡有美/英双发音按钮', sheet.speak >= 2);
  await shot('11-word-sheet');
  await page.click('#sw-star');
  await wait(250);
  check('加入生词本生效', await page.evaluate(() => Object.keys(window.__JD.S().starred).length >= 1));
  await page.click('#sw-close');
  await wait(400);
  check('词卡可关闭', await page.evaluate(() => !document.querySelector('#sheet-word').classList.contains('show')));

  // ---------------------------------------------------------------- 设置
  await page.click('#tabbar button[data-go="settings"]');
  await wait(400);
  await shot('12-settings');

  // ------------------------------------------------ 音色（回归：美式再不许是 Albert 那种鬼叫）
  const vinfo = await page.evaluate(() => window.__JD.voiceInfo());
  check('语音引擎已加载系统音色', vinfo.supported && vinfo.loaded && vinfo.ranked.length > 0,
    `${vinfo.ranked.length} 个候选 · 首选 ${vinfo.picked?.base}`);
  check('美式音色不是特效音色', !!vinfo.enUS && vinfo.enUS.novelty === false, JSON.stringify(vinfo.enUS));
  check('英式音色不是特效音色', !!vinfo.enGB && vinfo.enGB.novelty === false, JSON.stringify(vinfo.enGB));
  const prefCheck = await page.evaluate(() => {
    const sp = window.__JD.Speech;
    const has = n => sp.voices.some(v => sp.baseName(v).toLowerCase() === n && !sp.isNovelty(v) && /^en/i.test(v.lang || ''));
    const hd = v => !!v && /premium|enhanced|neural|natural|siri/i.test(v.name || '');
    const us = sp.pick('en-US'), gb = sp.pick('en-GB');
    return { us: us && sp.baseName(us), gb: gb && sp.baseName(gb),
      samantha: has('samantha'), daniel: has('daniel'), usHD: hd(us), gbHD: hd(gb) };
  });
  check('有 Samantha 时美式必须优选它或增强版',
    !prefCheck.samantha || prefCheck.us === 'Samantha' || prefCheck.usHD, JSON.stringify(prefCheck));
  check('有 Daniel 时英式必须优选它或增强版',
    !prefCheck.daniel || prefCheck.gb === 'Daniel' || prefCheck.gbHD, JSON.stringify(prefCheck));
  const vfilter = await page.evaluate(() => {
    const sp = window.__JD.Speech;
    const raw = sp.voices.filter(v => /^en/i.test(v.lang || ''));
    const nov = raw.filter(v => sp.isNovelty(v)).map(v => sp.baseName(v));
    const ranked = sp.ranked('en-US').concat(sp.ranked('en-GB')).map(v => sp.baseName(v));
    return { raw: raw.length, nov, leaked: nov.filter(n => ranked.includes(n)) };
  });
  check('特效音色全部被挡在候选之外', vfilter.leaked.length === 0,
    `英语音色 ${vfilter.raw} 个 / 屏蔽 ${vfilter.nov.length} 个：${vfilter.nov.slice(0, 6).join('、')}`);
  check('自动模式取自然度最高的音色', !!vinfo.picked && vinfo.picked.base === vinfo.ranked[0],
    `${vinfo.picked?.base} vs ${vinfo.ranked[0]}`);
  const chips = await page.evaluate(() => {
    const c = [...document.querySelectorAll('#voice-strip .voice-chip')];
    return { n: c.length, checked: c.filter(x => x.getAttribute('aria-checked') === 'true').length,
      label: document.querySelector('#voice-label').textContent,
      note: document.querySelector('#voice-note').textContent.slice(0, 90) };
  });
  check('音色选择器渲染出可选项', chips.n >= 2 && chips.checked === 1, JSON.stringify(chips));
  check('设置页写明当前用的音色', !!vinfo.picked && chips.label.includes(vinfo.picked.base), chips.label);
  const pickRes = await page.evaluate(async () => {
    const c = [...document.querySelectorAll('#voice-strip .voice-chip')];
    const target = c[2] || c[1];
    const uri = target.dataset.uri;
    target.click();
    await new Promise(r => setTimeout(r, 240));
    const info = window.__JD.voiceInfo();
    return { uri, saved: window.__JD.S().settings.voice[info.accent], picked: info.picked?.uri,
      checked: [...document.querySelectorAll('#voice-strip .voice-chip')]
        .filter(x => x.getAttribute('aria-checked') === 'true').map(x => x.dataset.uri),
      spoken: (window.__spoken || []).slice(-1)[0] || null };
  });
  check('点音色芯片即时切换并写入设置', pickRes.saved === pickRes.uri && pickRes.picked === pickRes.uri,
    JSON.stringify(pickRes).slice(0, 220));
  check('音色芯片单选态唯一', pickRes.checked.length === 1 && pickRes.checked[0] === pickRes.uri,
    JSON.stringify(pickRes.checked));
  check('选音色当场试听且音高正常', !!pickRes.spoken && pickRes.spoken.uri === pickRes.uri && pickRes.spoken.pitch === 1,
    JSON.stringify(pickRes.spoken));
  await page.evaluate(() => document.querySelector('#voice-strip .voice-chip[data-uri=""]').click());
  await wait(240);
  const autoBack = await page.evaluate(() => {
    const i = window.__JD.voiceInfo();
    return { saved: window.__JD.S().settings.voice[i.accent] || null, base: i.picked?.base, top: i.ranked[0] };
  });
  check('「自动」芯片回到优选音色', autoBack.saved === null && autoBack.base === autoBack.top, JSON.stringify(autoBack));
  const arrowRes = await page.evaluate(async () => {
    const c = [...document.querySelectorAll('#voice-strip .voice-chip')];
    c[0].focus();
    document.querySelector('#voice-strip').dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true }));
    await new Promise(r => setTimeout(r, 240));
    const after = [...document.querySelectorAll('#voice-strip .voice-chip')];
    return { checked: after.filter(x => x.getAttribute('aria-checked') === 'true').map(x => x.dataset.uri),
      focused: document.activeElement?.dataset?.uri ?? null,
      roving: after.filter(x => x.tabIndex === 0).length,
      fade: document.querySelector('.voice-scroll').classList.contains('more') };
  });
  check('音色条支持左右键切换且焦点跟随',
    arrowRes.checked.length === 1 && arrowRes.focused === arrowRes.checked[0] && arrowRes.roving === 1,
    JSON.stringify(arrowRes));
  check('音色条可横滑且有边缘渐隐提示', arrowRes.fade === true);
  await page.evaluate(() => document.querySelector('#voice-strip .voice-chip[data-uri=""]').click());
  await wait(200);
  await page.click('#voice-test');
  await wait(220);
  const testSpoken = await page.evaluate(() => (window.__spoken || []).slice(-1)[0] || null);
  check('试听按钮真的发起朗读', !!testSpoken && testSpoken.text === 'beautiful' && testSpoken.pitch === 1,
    JSON.stringify(testSpoken));
  check('控制台同步显示当前音色', await page.evaluate(() => {
    const t = document.querySelector('#rail-voice').textContent;
    const v = window.__JD.voiceInfo().picked;
    return !!v && t === v.base;
  }));
  await shot('12-settings-voice');

  await page.click('#set-accent button[data-accent="en-GB"]');
  await wait(200);
  check('英式口音切换生效', await page.evaluate(() => window.__JD.S().settings.accent === 'en-GB'));
  const gbSpoken = await page.evaluate(() => {
    const last = (window.__spoken || []).slice(-1)[0] || null;
    const want = window.__JD.Speech.pick('en-GB');
    return { last, want: want ? want.name : null, novelty: want ? window.__JD.Speech.isNovelty(want) : null };
  });
  check('切换英式后立刻用英式音色朗读',
    !!gbSpoken.last && gbSpoken.last.voice === gbSpoken.want && gbSpoken.novelty === false,
    JSON.stringify(gbSpoken));
  await page.click('#set-tap');
  await wait(200);
  check('点卡即发音可关闭', await page.evaluate(() => window.__JD.S().settings.tapToSpeak === false));
  await page.click('#set-tap');
  await page.click('#set-sound');
  await wait(200);
  check('音效开关双向同步', await page.evaluate(() => {
    const on = window.__JD.S().settings.sound;
    return document.querySelector('#btn-sound').classList.contains('on') === on
      && document.querySelector('#set-sound').getAttribute('aria-checked') === String(on);
  }));
  await page.click('#set-sound');
  await page.evaluate(() => {
    const r = document.querySelector('#set-rate');
    r.value = '0.6'; r.dispatchEvent(new Event('input', { bubbles: true }));
  });
  await wait(200);
  check('语速滑杆联动', await page.evaluate(() =>
    Math.abs(window.__JD.S().settings.rate - 0.6) < 1e-6
    && document.querySelector('#rate-label').textContent.includes('0.6')));
  const stepBefore = await page.evaluate(() => window.__JD.S().settings.dailyNew);
  await page.click('.stepper button[data-step="dailyNew"][data-d="5"]');
  await wait(200);
  check('每日新词步进器', await page.evaluate(b => window.__JD.S().settings.dailyNew === b + 5, stepBefore));
  await page.click('.stepper button[data-step="dailyReview"][data-d="-10"]');
  await wait(200);
  check('每日复习步进器（修复过闭合标签）',
    await page.evaluate(() => window.__JD.S().settings.dailyReview === 30));
  check('设置页无溢出', (await overflowAudit()).length === 0, (await overflowAudit()).join('; '));

  // ---------------------------------------------------------------- 内容体检
  await page.click('#set-qa');
  await wait(2500);
  const qa = await page.evaluate(() => {
    const s = document.querySelector('#sheet-qa');
    return { open: s.classList.contains('show'), text: s.textContent.replace(/\s+/g, ' ').slice(0, 400),
      rows: s.querySelectorAll('tr').length };
  });
  check('内容体检抽屉打开并出表', qa.open && qa.rows >= 5, qa.text);
  check('原型侧压测同样零歧义', /歧义/.test(qa.text) && !/[1-9]\d* 个歧义/.test(qa.text));
  await shot('13-qa-sheet');
  await page.click('#qa-close');
  await wait(400);

  // ---------------------------------------------------------------- 导出 / 持久化
  const dl = page.waitForEvent('download', { timeout: 8000 }).catch(() => null);
  await page.click('#set-export');
  const download = await dl;
  check('导出学习数据触发下载', !!download, download ? download.suggestedFilename() : '无下载事件');

  const stored = await page.evaluate(() => localStorage.getItem('jiandanci.prototype.v1'));
  check('localStorage 持久化', !!stored && stored.length > 500, `${stored?.length ?? 0} 字节`);
  spokenLog.push(...await drainSpoken());
  await page.reload();
  await wait(800);
  await installSpeechSpy();
  const afterReload = await page.evaluate(() => ({
    cards: Object.keys(window.__JD.S().cards).length,
    book: window.__JD.S().activeBook,
    accent: window.__JD.S().settings.accent,
    rate: window.__JD.S().settings.rate,
  }));
  check('刷新后进度与设置都还在',
    afterReload.cards >= 15 && afterReload.book === 'toefl'
    && afterReload.accent === 'en-GB' && Math.abs(afterReload.rate - 0.6) < 1e-6,
    JSON.stringify(afterReload));

  // ---------------------------------------------------------------- replay 稳定性
  for (let i = 0; i < 3; i++) {
    await page.evaluate(() => window.__JD.startSession({}));
    await wait(350);
    await solveRound();
    await wait(950);
    await page.evaluate(() => window.__JD.go('home'));
    await wait(250);
  }
  const stability = await page.evaluate(() => ({
    canvases: document.querySelectorAll('#fx').length,
    enCards: document.querySelectorAll('#col-en .pcard').length,
    zhCards: document.querySelectorAll('#col-zh .pcard').length,
    screen: window.__JD.state().screen,
  }));
  check('反复开局不堆积 DOM / 画布',
    stability.canvases === 1 && stability.enCards <= 5 && stability.zhCards <= 5,
    JSON.stringify(stability));

  // 整局跑下来，任何一次朗读都不许落到特效音色上
  spokenLog.push(...await drainSpoken());
  const novNames = await page.evaluate(() => {
    const sp = window.__JD.Speech;
    return sp.voices.filter(v => sp.isNovelty(v)).map(v => v.name);
  });
  const real = spokenLog.filter(x => x.volume > 0);
  const badUtter = real.filter(x => x.voice && novNames.includes(x.voice));
  check('全程朗读没有一次用到特效音色', real.length > 0 && badUtter.length === 0,
    `${real.length} 次朗读 / 越界 ${badUtter.length} 次 / 音色 ${[...new Set(real.map(x => x.voice))].join('、')}`);
  check('朗读语速跟随设置且音高恒为 1',
    real.every(x => x.pitch === 1 && x.rate >= 0.5 && x.rate <= 1.2),
    JSON.stringify([...new Set(real.map(x => x.rate))]));
  check('每次朗读都拿到了具体音色（没有空音色降级）', real.every(x => !!x.voice),
    `${real.filter(x => !x.voice).length} 次空音色`);

  // 键盘操作
  await page.evaluate(() => window.__JD.startSession({}));
  await wait(450);
  await page.keyboard.press('1');
  await wait(150);
  await page.keyboard.press('q');
  await wait(650);
  const kb = await page.evaluate(() => window.__JD.state().session?.all ?? -1);
  check('键盘 1 / Q 可完成一次配对', kb >= 1, `all=${kb}`);
  await page.keyboard.press('Escape');
  await wait(600);
  if (await screenName() === 'result') { await page.click('#btn-home'); await wait(300); }
  check('Esc 退出本局', await screenName() === 'home');

  // ---------------------------------------------------------------- 重置
  await page.evaluate(() => window.__JD.go('settings'));
  await wait(350);
  await page.click('#set-reset');
  await wait(250);
  const armed = await page.evaluate(() => document.querySelector('#set-reset').textContent);
  await page.click('#set-reset');
  await wait(600);
  const reset = await page.evaluate(() => ({
    cards: Object.keys(window.__JD.S().cards).length,
    total: document.querySelector('#m-total')?.textContent,
  }));
  check('重置需二次确认', /确认|再点|真的/.test(armed), armed.replace(/\s+/g, ' ').slice(0, 60));
  check('重置清空学习记录', reset.cards === 0, JSON.stringify(reset));

  // ---------------------------------------------------------------- 移动端
  const mob = await browser.newContext({
    viewport: { width: 390, height: 844 }, deviceScaleFactor: 3, isMobile: true, hasTouch: true,
  });
  const mp = await mob.newPage();
  mp.on('pageerror', e => errors.push('mobile pageerror: ' + e.message));
  mp.on('console', m => { if (m.type() === 'error') errors.push('mobile console: ' + m.text()); });
  await mp.goto(URL);
  await mp.waitForTimeout(800);
  const mLayout = await mp.evaluate(() => ({
    railHidden: getComputedStyle(document.querySelector('.rail')).display === 'none',
    overflow: document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
    startVisible: !!document.querySelector('#btn-start').getBoundingClientRect().height,
    tabbar: document.querySelectorAll('#tabbar button').length,
  }));
  check('移动端侧栏隐藏、无横向溢出', mLayout.railHidden && !mLayout.overflow, JSON.stringify(mLayout));
  check('移动端主按钮与底栏可达', mLayout.startVisible && mLayout.tabbar >= 4);
  await mp.screenshot({ path: resolve(SHOTS, '20-mobile-home.png') });
  await mp.click('#btn-start');
  await mp.waitForTimeout(700);
  const mMatch = await mp.evaluate(() => {
    const cards = [...document.querySelectorAll('.pcard')];
    const r = cards.map(c => c.getBoundingClientRect());
    return {
      n: cards.length,
      offscreen: r.filter(x => x.right > innerWidth + 1 || x.left < -1).length,
      zero: r.filter(x => x.height < 8).length,
      overflow: document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
      scroll: (() => { const sc = document.querySelector('.sc[data-screen="match"]'); return sc.scrollHeight - sc.clientHeight; })(),
      footBottom: Math.round(document.querySelector('.match-foot').getBoundingClientRect().bottom),
      limit: (() => {
        // 配对局是沉浸态，底栏故意隐藏；此时边界是屏幕底而不是底栏顶。
        const tb = document.querySelector('#tabbar').getBoundingClientRect();
        return Math.round(tb.height > 8 ? tb.top : document.querySelector('.screen').getBoundingClientRect().bottom);
      })(),
      heights: r.map(x => Math.round(x.height)),
    };
  });
  check('移动端 10 张牌全部在屏内且有高度',
    mMatch.n === 10 && mMatch.offscreen === 0 && mMatch.zero === 0 && !mMatch.overflow,
    JSON.stringify(mMatch));
  check('移动端配对页一屏放得下，跳过按钮不被遮挡',
    mMatch.scroll <= 1 && mMatch.footBottom <= mMatch.limit + 1,
    `滚动 ${mMatch.scroll}px · 脚 ${mMatch.footBottom} / 边界 ${mMatch.limit} · 卡高 ${Math.min(...mMatch.heights)}–${Math.max(...mMatch.heights)}`);
  await mp.screenshot({ path: resolve(SHOTS, '21-mobile-match.png') });
  // 移动端完成一局
  for (let i = 0; i < 5; i++) {
    const w = await mp.evaluate(() => document.querySelector('#col-en .pcard:not(.matched)')?.dataset.w);
    if (!w) break;
    await mp.click(`#col-en .pcard[data-w="${w}"]`);
    await mp.click(`#col-zh .pcard[data-w="${w}"]`);
    await mp.waitForTimeout(400);
  }
  await mp.waitForTimeout(1000);
  check('移动端可完成整局', await mp.evaluate(() => window.__JD.state().session?.idx >= 1));
  await mp.screenshot({ path: resolve(SHOTS, '22-mobile-round2.png') });
  // 移动端设置页：音色条不能撑破机身
  await mp.evaluate(() => window.__JD.go('settings'));
  await mp.waitForTimeout(600);
  const mVoice = await mp.evaluate(() => {
    const strip = document.querySelector('#voice-strip');
    const row = document.querySelector('.voice-row').getBoundingClientRect();
    const chips = [...document.querySelectorAll('#voice-strip .voice-chip')];
    const test = document.querySelector('#voice-test').getBoundingClientRect();
    return { overflow: document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
      chips: chips.length, scrollable: strip.scrollWidth > strip.clientWidth + 4,
      rowRight: Math.round(row.right), vw: innerWidth,
      testInside: test.right <= innerWidth + 1 && test.width > 30,
      picked: window.__JD.voiceInfo().picked?.base,
      novelty: window.__JD.voiceInfo().novelty };
  });
  check('移动端音色条横滑不撑破机身',
    !mVoice.overflow && mVoice.chips >= 2 && mVoice.scrollable && mVoice.testInside && mVoice.rowRight <= mVoice.vw + 1,
    JSON.stringify(mVoice));
  check('移动端默认音色同样是自然人声', !!mVoice.picked && mVoice.novelty === false, JSON.stringify(mVoice));
  await mp.screenshot({ path: resolve(SHOTS, '25-mobile-settings-voice.png') });
  await mob.close();

  // ---------------------------------------------------------------- 窄屏边界
  await page.setViewportSize({ width: 900, height: 700 });
  await wait(500);
  await page.evaluate(() => window.__JD.go('home'));
  await wait(400);
  await shot('23-tablet-900');
  const narrow = await page.evaluate(() =>
    document.documentElement.scrollWidth > document.documentElement.clientWidth + 1);
  check('900px 断点无横向溢出', !narrow);

  await page.setViewportSize({ width: 1440, height: 900 });
  await wait(400);
  await page.evaluate(() => window.__JD.go('home'));
  await wait(500);
  await shot('24-desktop-final');

  // ------------------------------------------------- 开局歧义探针（跨进程）
  // 内容体检只压 makeRound(25 词窗口)，查不出 buildSession 兜底硬塞导致的同屏歧义。
  // 这条把完整开局探针拉进同一道闸门，防止那个 6.9% 的缺陷回归。
  try {
    const { execFileSync } = await import('node:child_process');
    const out = execFileSync(process.execPath, [resolve(HERE, 'probe_rounds.mjs'), '40'],
      { encoding: 'utf8', cwd: resolve(HERE, '../..') });
    const m = out.match(/歧义局 (\d+) · 歧义对 (\d+) · 局数承诺不符 (\d+) · 非 5 对局 (\d+)/);
    check('1,440 次完整开局：0 歧义局 / 0 承诺不符',
      !!m && m[1] === '0' && m[2] === '0' && m[3] === '0' && m[4] === '0',
      m ? m[0] : out.split('\n').slice(0, 2).join(' | '));
  } catch (e) {
    check('1,440 次完整开局：0 歧义局 / 0 承诺不符', false, String(e.stdout || e.message).split('\n').slice(0, 3).join(' | '));
  }

  check('全程零控制台错误 / 未捕获异常', errors.length === 0, errors.slice(0, 6).join(' | '));
}

main()
  .catch(e => { errors.push('harness: ' + e.stack); check('测试脚本自身未崩溃', false, e.message); })
  .finally(async () => {
    const passed = results.filter(r => r.ok).length;
    writeFileSync(resolve(HERE, 'report.json'),
      JSON.stringify({ passed, total: results.length, errors, results }, null, 2));
    console.log(`\n${passed}/${results.length} 通过 · 截图 ${SHOTS}`);
    if (browser) await browser.close();
    process.exit(passed === results.length ? 0 : 1);
  });