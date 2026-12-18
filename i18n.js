/* i18n.js — 화면 글자를 고른 언어·사투리로 바꿔요 (곰새기 기록장 · MBTI 제주 맞춤 추천 지도 공용)
   방식: 앱은 한국어(표준어)로 화면을 그리고, 이 파일이 그 글자를 사전(lang/코드.js)에서 찾아 바꿔요.
   - 사전 열쇠는 한국어 원문이에요. 숫자·시간·장소 이름·MBTI는 {0} {1}처럼 자리표로 바꿔서 찾아요 (장소 이름은 길 찾기·택시용으로 한국어 그대로 둬요).
   - 사전에 없는 글자는 외국어면 영어 사전에서 찾고, 그래도 없으면 한국어로 둬요. 사투리는 없으면 표준어 그대로예요.
   - 번역·사투리는 AI가 만든 초안이라 원어민·지역민 확인 전이에요 (화면에도 밝혀요). */
(function () {
  const LANGS = [
    { code: "ko", name: "한국어", ko: "표준어", sub: "Korean", html: "ko" },   // ko: 이름 옆 괄호에 쓰는 한국어 이름
    { code: "zh", name: "简体中文", ko: "중국어 간체", sub: "中国 · 新加坡", html: "zh-Hans", rank: 1 },
    { code: "zh-Hant", name: "繁體中文", ko: "중국어 번체", sub: "台灣 · 香港", html: "zh-Hant", rank: 2 },
    { code: "ja", name: "日本語", ko: "일본어", sub: "日本", html: "ja", rank: 3 },
    { code: "en", name: "English", ko: "영어", sub: "USA · Singapore", html: "en", rank: 4 },
    { code: "id", name: "Bahasa Indonesia", ko: "인도네시아어", sub: "Indonesia", html: "id", rank: 7 },
    { code: "ms", name: "Bahasa Melayu", ko: "말레이어", sub: "Malaysia", html: "ms", rank: 8 },
    { code: "th", name: "ไทย", ko: "태국어", sub: "ประเทศไทย", html: "th", rank: 9 },
    { code: "ko-gs", name: "경상도 사투리", sub: "부산 · 대구 · 경남 · 경북", html: "ko", dialect: true },
    { code: "ko-jl", name: "전라도 사투리", sub: "광주 · 전남 · 전북", html: "ko", dialect: true },
    { code: "ko-cc", name: "충청도 사투리", sub: "대전 · 충남 · 충북", html: "ko", dialect: true },
    { code: "ko-gw", name: "강원도 사투리", sub: "강릉 · 춘천 · 원주", html: "ko", dialect: true },
    { code: "ko-jj", name: "제주어", ko: "제주 사투리", sub: "제주도 도민", html: "ko", dialect: true }
  ];
  const label = (L) => (L.ko ? `${L.name} (${L.ko})` : L.name);   // 예: 日本語 (일본어)
  const KEY = "jeju-app-lang", HANGUL = /[가-힣]/, INLINE = new Set(["B", "STRONG", "I", "EM", "SMALL", "BR", "U"]);
  const ATTRS = ["placeholder", "aria-label", "title", "alt"];
  let code = "ko", dict = null, fallback = null, tokenRe = null, busy = false, rec = null;
  const miss = new Set();
  const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

  function setNouns(list) {   // 장소·지역 이름: 길수록 먼저 맞춰요 (애월항 → 애월보다 먼저)
    const ns = [...new Set(list.filter((x) => x && HANGUL.test(x)))].sort((a, b) => b.length - a.length).map(esc);
    tokenRe = new RegExp(`${ns.length ? ns.join("|") + "|" : ""}\\b[EI][SN][TF][JP]\\b|\\d+(?:[.,:~]\\d+)*`, "g");
  }
  function norm(s) {   // "애월에서 11km" → { key: "{0}에서 {1}km", vals: ["애월", "11"] }
    const vals = []; const key = s.replace(/\s+/g, " ").trim().replace(tokenRe || /\d+(?:[.,:~]\d+)*/g, (m) => { vals.push(m); return `{${vals.length - 1}}`; });
    return { key, vals };
  }
  const fill = (t, vals) => t.replace(/\{(\d+)\}/g, (m, i) => (vals[+i] !== undefined ? vals[+i] : m));
  function tr(s) {   // 한 덩어리 번역. 못 찾으면 null
    if (!HANGUL.test(s)) return null;
    const n = norm(s);
    if (rec) rec.add(n.key);
    const t = (dict && dict[n.key]) || (fallback && fallback[n.key]);
    if (t) return fill(t, n.vals);
    if (s.includes(" · ")) {   // "시원한 바다 풍경이야 · 가족이랑 가기 좋아" 처럼 이어 붙인 글은 조각마다
      const parts = s.split(" · "), out = parts.map((p) => tr(p));
      if (out.some((x) => x !== null)) return parts.map((p, i) => (out[i] !== null ? out[i] : p)).join(" · ");
    }
    if (dict) miss.add(n.key);
    return null;
  }
  const isUnit = (el) => [...el.children].every((c) => INLINE.has(c.tagName) && !c.attributes.length && isUnit(c));
  function textNode(node) {
    const v = node.nodeValue; if (!HANGUL.test(v)) return;
    const t = tr(v); if (t === null) return;
    const lead = v.match(/^\s*/)[0], tail = v.match(/\s*$/)[0]; node.nodeValue = lead + t + tail;
  }
  function apply(root) {
    if (!root || (code === "ko" && !rec)) return;
    if (root.nodeType === 3) { textNode(root); return; }
    if (root.nodeType !== 1 || /^(SCRIPT|STYLE)$/.test(root.tagName) || root.getAttribute("translate") === "no") return;   // translate="no": 기사님께 보여 줄 한국어 등은 그대로
    const field = /^(TEXTAREA|INPUT)$/.test(root.tagName);   // 입력 칸은 안내 글(placeholder)만 바꾸고, 사용자가 쓴 글은 건드리지 않아요
    ATTRS.forEach((a) => { const v = root.getAttribute && root.getAttribute(a); if (v && HANGUL.test(v)) { const t = tr(v); if (t !== null) root.setAttribute(a, t); } });
    if (field) return;
    if (root.children.length && isUnit(root) && HANGUL.test(root.textContent)) {   // <b>·<br> 같은 꾸밈만 있는 덩어리는 문장째로
      const t = tr(root.innerHTML); if (t !== null) { root.innerHTML = t; return; }
      if (rec) return;   // 모을 때는 덩어리 열쇠만 (조각은 사전에 없을 때만 써요)
    }
    [...root.childNodes].forEach(apply);
  }
  function run(root) { busy = true; try { apply(root); if (root === document.body && document.title) { const t = tr(document.title); if (t !== null) document.title = t; } } finally { busy = false; } }

  const obs = new MutationObserver((list) => {
    if (busy || (code === "ko" && !rec)) return;
    busy = true;
    try { list.forEach((m) => { if (m.type === "characterData") apply(m.target); else m.addedNodes.forEach(apply); }); }
    finally { obs.takeRecords(); busy = false; }
  });
  function load(c, cb) {   // lang/코드.js 를 불러와요 (window.I18N_DICT[코드] = {...})
    window.I18N_DICT = window.I18N_DICT || {};
    if (window.I18N_DICT[c]) return cb();
    const s = document.createElement("script"); s.src = "lang/" + c + ".js"; s.onload = cb; s.onerror = cb; document.head.appendChild(s);
  }
  function start(c) {
    const L = LANGS.find((x) => x.code === c) || LANGS[0]; code = L.code;
    document.documentElement.lang = L.html;
    if (code === "ko") return;
    const go = () => { dict = window.I18N_DICT[code] || null; fallback = L.dialect || code === "en" ? null : window.I18N_DICT.en || null; run(document.body); };
    load(code, () => (L.dialect || code === "en" ? go() : load("en", go)));
  }
  function guess() {   // 처음 열면 휴대폰 언어를 따라가요
    const n = (navigator.language || "ko").toLowerCase();
    if (n.startsWith("ko")) return "ko";
    if (n.startsWith("zh")) return /tw|hk|mo|hant/.test(n) ? "zh-Hant" : "zh";
    const two = n.slice(0, 2); return LANGS.some((x) => x.code === two) ? two : "en";
  }
  let saved = null; try { saved = localStorage.getItem(KEY); } catch (e) {}
  window.I18N = {
    LANGS, miss, label,
    TITLE: "🌐 언어 선택 · Language · 语言选择",   // 어느 언어로 보고 있어도 찾을 수 있게 한국어·영어·중국어로 늘 같이 써요
    get code() { return code; },
    get isKo() { return code === "ko" || code.startsWith("ko-"); },
    t: (s) => { const r = tr(s); return r === null ? s : r; },   // 앱 코드에서 글자 하나를 직접 바꿀 때
    init(nouns) { setNouns(nouns || []); obs.observe(document.body, { childList: true, subtree: true, characterData: true }); start(saved || guess()); },
    set(c) { try { localStorage.setItem(KEY, c); } catch (e) {} location.reload(); },
    record() { rec = new Set(); run(document.body); return rec; },   // 개발용: 화면에 나온 한국어 열쇠 모으기
    stopRecord() { const r = rec; rec = null; return r ? [...r] : []; }
  };
})();
