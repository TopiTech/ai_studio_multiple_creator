function __aiStudioIsViewportHidden() {
  const docEl = document.documentElement;
  return Boolean(docEl && (docEl.clientWidth === 0 || docEl.clientHeight === 0));
}

function __aiStudioIsVisuallyHiddenClassOrStyle(node, style) {
  if (!node) return false;
  const cls = typeof node.className === 'string'
    ? node.className
    : (node.className && typeof node.className.baseVal === 'string' ? node.className.baseVal : '');
  if (cls && /(?:^|\s)(?:sr-only|cdk-visually-hidden|visually-hidden)(?:\s|$)/i.test(cls)) {
    return true;
  }
  if (!style) return false;
  if (style.clip === 'rect(0px, 0px, 0px, 0px)') return true;
  const clipPath = typeof style.clipPath === 'string' ? style.clipPath.trim() : '';
  if (clipPath && /^inset\((?:50|100)%/.test(clipPath)) return true;
  if (
    style.overflow === 'hidden' &&
    style.position === 'absolute' &&
    style.width === '1px' &&
    style.height === '1px'
  ) {
    return true;
  }
  if (style.width === '0px' && style.height === '0px' && style.overflow === 'hidden') {
    return true;
  }
  return false;
}

function __aiStudioIsSrOnlyOrExplicitZero(node, style) {
  if (__aiStudioIsVisuallyHiddenClassOrStyle(node, style)) return true;
  if (!node) return false;
  const inlineStyle = node.style;
  const inlineW = inlineStyle && typeof inlineStyle.width === 'string' ? inlineStyle.width.trim() : '';
  const inlineH = inlineStyle && typeof inlineStyle.height === 'string' ? inlineStyle.height.trim() : '';
  const isZeroCss = (v) => /^0(?:\.0+)?(?:px|%|em|rem|vw|vh)?$/i.test(v);
  if (inlineW && inlineH && isZeroCss(inlineW) && isZeroCss(inlineH)) {
    return true;
  }
  const attrW = node.getAttribute ? (node.getAttribute('width') || '').trim() : '';
  const attrH = node.getAttribute ? (node.getAttribute('height') || '').trim() : '';
  if (attrW === '0' || attrH === '0') {
    return true;
  }
  return false;
}

function __aiStudioIsAncestorSrOnlyOrHiddenBox(node, style) {
  return __aiStudioIsVisuallyHiddenClassOrStyle(node, style);
}

function isVisible(el, visCache) {
  if (!el || !el.isConnected) return false;
  if (visCache && visCache.has(el)) return visCache.get(el);
  const walked = [];
  const store = (v) => {
    if (visCache) {
      visCache.set(el, v);
      if (v) {
        for (const ancestor of walked) {
          visCache.set(ancestor, true);
        }
      }
    }
    return v;
  };
  if (el.hidden) return store(false);
  const viewportHidden = __aiStudioIsViewportHidden();
  const style = window.getComputedStyle(el);
  if (style.display === 'none' || style.visibility === 'hidden' || style.opacity === '0') {
    return store(false);
  }
  if (__aiStudioIsVisuallyHiddenClassOrStyle(el, style)) {
    return store(false);
  }
  if (viewportHidden && __aiStudioIsSrOnlyOrExplicitZero(el, style)) {
    return store(false);
  }
  let cur = el.parentElement;
  while (cur && cur !== document.documentElement) {
    if (visCache && visCache.has(cur)) {
      if (!visCache.get(cur)) return store(false);
      break;
    }
    if (cur.hidden) {
      if (visCache) visCache.set(cur, false);
      return store(false);
    }
    const parentStyle = window.getComputedStyle(cur);
    if (
      parentStyle.display === 'none' ||
      parentStyle.visibility === 'hidden' ||
      parentStyle.opacity === '0' ||
      __aiStudioIsAncestorSrOnlyOrHiddenBox(cur, parentStyle)
    ) {
      if (visCache) visCache.set(cur, false);
      return store(false);
    }
    walked.push(cur);
    cur = cur.parentElement;
  }
  if (viewportHidden) {
    return store(true);
  }
  const rect = el.getBoundingClientRect();
  return store(rect.width > 0 && rect.height > 0);
}

function __aiStudioGetCleanText(el) {
  if (!el) return '';
  const parts = [];
  const walk = (node) => {
    if (!node) return;
    if (node.nodeType === 3) {
      const t = (node.nodeValue || '').trim();
      if (t) parts.push(t);
      return;
    }
    if (node.nodeType !== 1) return;
    const tag = (node.tagName || '').toUpperCase();
    if (tag === 'MAT-ICON' || tag === 'SVG' || tag === 'SCRIPT' || tag === 'STYLE') return;
    const cls = typeof node.className === 'string' ? node.className : '';
    if (cls.includes('material-icons') || cls.includes('material-symbols')) return;
    for (const child of node.childNodes) {
      walk(child);
    }
  };
  walk(el);
  return parts.join(' ').replace(/\s+/g, ' ').trim();
}

function __aiStudioIsStopButtonText(btn) {
  if (!btn) return false;
  const aria = (btn.getAttribute && btn.getAttribute('aria-label')) || '';
  if (__aiStudioMatchesStopText(aria)) return true;
  const cleanTxt = __aiStudioGetCleanText(btn).toLowerCase();
  if (cleanTxt) {
    return __aiStudioMatchesStopText(cleanTxt);
  }
  const rawTxt = (btn.innerText || btn.textContent || '').replace(/\s+/g, ' ').trim().toLowerCase();
  return rawTxt === 'stop_circle' || __aiStudioMatchesStopText(rawTxt);
}

function __aiStudioEnqueuePaneAction(fn) {
  const prev = window.__aiStudioPaneActionQueue || Promise.resolve();
  const task = prev.catch(() => {}).then(fn);
  window.__aiStudioPaneActionQueue = task;
  return task;
}

function __aiStudioEnsureAbortRegistry() {
  if (typeof window.__aiStudioMultiAbortBroadcast !== 'function') {
    window.__aiStudioMultiAbortBroadcast = (epoch) => {
      if (typeof epoch !== 'number') return;
      if (!(window.__aiStudioMultiAbortedEpochs instanceof Set)) {
        window.__aiStudioMultiAbortedEpochs = new Set();
      }
      window.__aiStudioMultiAbortedEpochs.add(epoch);
      while (window.__aiStudioMultiAbortedEpochs.size > 100) {
        const oldest = window.__aiStudioMultiAbortedEpochs.values().next().value;
        if (oldest === undefined) break;
        window.__aiStudioMultiAbortedEpochs.delete(oldest);
      }
      if (
        typeof window.__aiStudioMultiBroadcastEpoch !== 'number' ||
        epoch > window.__aiStudioMultiBroadcastEpoch
      ) {
        window.__aiStudioMultiBroadcastEpoch = epoch;
      }
    };
  }
  if (typeof window.__aiStudioMultiAbortRunSettings !== 'function') {
    window.__aiStudioMultiAbortRunSettings = (epoch) => {
      if (typeof epoch !== 'number') return;
      if (!(window.__aiStudioAbortedRunSettingsEpochs instanceof Set)) {
        window.__aiStudioAbortedRunSettingsEpochs = new Set();
      }
      window.__aiStudioAbortedRunSettingsEpochs.add(epoch);
      while (window.__aiStudioAbortedRunSettingsEpochs.size > 100) {
        const oldest = window.__aiStudioAbortedRunSettingsEpochs.values().next().value;
        if (oldest === undefined) break;
        window.__aiStudioAbortedRunSettingsEpochs.delete(oldest);
      }
      if (
        typeof window.__aiStudioRunSettingsEpoch !== 'number' ||
        epoch > window.__aiStudioRunSettingsEpoch
      ) {
        window.__aiStudioRunSettingsEpoch = epoch;
      }
    };
  }
}

const __AI_STUDIO_NON_GEN_STOP_SCOPE =
  'ms-run-settings, ms-navbar, header, nav, mat-dialog-container, .cdk-overlay-container, ms-attachment, ms-attachment-preview';
const __AI_STUDIO_GEN_STOP_SCOPE =
  'ms-run-button, run-button, ms-prompt-input-wrapper, ms-prompt-box, ms-chat-turn';

function __aiStudioIsExcludedStopCandidate(el) {
  if (!el || !el.closest) return false;
  try {
    return Boolean(el.closest(__AI_STUDIO_NON_GEN_STOP_SCOPE));
  } catch (_) {
    return false;
  }
}

function __aiStudioMatchesStopText(text) {
  const s = String(text || '');
  if (!s) return false;
  return /(?:^|[\s\-_/()[\]:;,])(stop|cancel)(?:$|[\s\-_/()[\]:;,])/i.test(s) ||
    /(?:停止|キャンセル)/.test(s);
}

function __aiStudioMatchesResetOrCloseText(text) {
  const s = String(text || '');
  if (!s) return false;
  return /(?:^|[\s\-_/()[\]:;,])(reset|close)(?:$|[\s\-_/()[\]:;,])/i.test(s);
}

function __aiStudioIsStopButtonElement(el) {
  if (!el || el.nodeType !== 1) return false;
  if (__aiStudioIsExcludedStopCandidate(el)) return false;
  try {
    if (el.matches && el.matches('ms-stop-button, button.stop-button')) {
      return true;
    }
  } catch (_) {}
  const tag = (el.tagName || '').toUpperCase();
  if (tag !== 'BUTTON' && !(el.getAttribute && el.getAttribute('role') === 'button')) {
    return false;
  }
  const aria = (el.getAttribute && el.getAttribute('aria-label')) || '';
  return __aiStudioMatchesStopText(aria);
}

function __aiStudioFindVisibleStopButtons(root = document) {
  const found = [];
  const seen = new Set();
  const visCache = new Map();
  const add = (el) => {
    if (!el || seen.has(el) || __aiStudioIsExcludedStopCandidate(el) || !isVisible(el, visCache)) return;
    seen.add(el);
    found.push(el);
  };
  try {
    root.querySelectorAll('ms-stop-button, button.stop-button').forEach(add);
  } catch (_) {}
  try {
    const scopeNodes = root.querySelectorAll(__AI_STUDIO_GEN_STOP_SCOPE);
    if (scopeNodes && scopeNodes.length > 0) {
      for (const scopeNode of scopeNodes) {
        if (__aiStudioIsExcludedStopCandidate(scopeNode)) continue;
        const candidates = scopeNode.querySelectorAll('button[aria-label], [role="button"][aria-label]');
        for (const el of candidates) {
          if (__aiStudioMatchesStopText(el.getAttribute('aria-label'))) {
            add(el);
          }
        }
      }
    } else {
      const candidates = root.querySelectorAll('button[aria-label], [role="button"][aria-label]');
      for (const el of candidates) {
        if (__aiStudioMatchesStopText(el.getAttribute('aria-label'))) {
          add(el);
        }
      }
    }
  } catch (_) {}
  return found;
}

function __aiStudioNodeContainsStopButton(node) {
  if (!node || node.nodeType !== 1) return false;
  if (__aiStudioIsStopButtonElement(node)) return true;
  try {
    if (node.querySelector && node.querySelector('ms-stop-button, button.stop-button')) {
      return true;
    }
    if (node.querySelectorAll) {
      const labeled = node.querySelectorAll('button[aria-label], [role="button"][aria-label]');
      for (const el of labeled) {
        if (
          !__aiStudioIsExcludedStopCandidate(el) &&
          __aiStudioMatchesStopText(el.getAttribute('aria-label'))
        ) {
          return true;
        }
      }
    }
  } catch (_) {}
  return false;
}

function hashKey(str) {
  if (!str || str.length <= 256) return str;
  let h = 2166136261;
  for (let i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return str.length + ':' + str.slice(0, 64) + ':' + str.slice(-64) + ':' + (h >>> 0).toString(16);
}

function __aiStudioImageSrcKey(img) {
  if (!img || !img.src) return '';
  const src = img.src;
  const len = src.length;
  if (len <= 256) return src;
  if (!(window.__aiStudioMultiSrcHashCache instanceof WeakMap)) {
    window.__aiStudioMultiSrcHashCache = new WeakMap();
  }
  const cache = window.__aiStudioMultiSrcHashCache;
  const cached = cache.get(img);
  if (cached && cached.src === src) {
    return cached.hash;
  }
  const hash = hashKey(src);
  cache.set(img, { src, hash });
  return hash;
}

function __aiStudioIsUserTurn(turn) {
  if (!turn) return false;
  try {
    if (turn.matches && turn.matches(
      '[data-turn-role="user"], [data-role="user"], [data-message-author-role="user"], ' +
      '[data-author="user"], .user-turn, [class*="user-turn" i]'
    )) {
      return true;
    }
    if (turn.querySelector && turn.querySelector(
      'ms-user-turn, ms-user-query, ms-user-message, .user-turn, .user-query, ' +
      '.user-message, [class*="user-query" i]'
    )) {
      return true;
    }
  } catch (_) {}
  return false;
}

function __aiStudioFindTargetTurn(root = document) {
  let turns = [];
  try {
    turns = Array.from(root.querySelectorAll('ms-chat-turn'));
  } catch (_) {
    turns = [];
  }
  if (turns.length === 0) return null;
  const lastTurn = turns[turns.length - 1];
  return __aiStudioIsUserTurn(lastTurn) ? null : lastTurn;
}

function __aiStudioScanErrorBanners(root = document) {
  const rateKeywords = [
    'too many requests',
    'rate limit',
    'quota exceeded',
    'resource exhausted',
    'resource_exhausted',
    "you've reached your limit",
    'reached your limit',
    'try again later',
    'access denied',
    'permission denied',
    '制限に達しました',
    'リクエストが多すぎます',
    'しばらくしてから',
    '利用制限'
  ];
  const alertSelectors = [
    '[role="alert"]',
    'mat-snack-bar-container',
    '.mat-mdc-snack-bar-label',
    '.error-message',
    'ms-toast',
    'ms-error-banner',
    '.cdk-overlay-container [role="status"]'
  ];
  const http429Re =
    /(?:^|[\s:(\["'])(?:http\s+|status\s+|code\s+|error\s+|too\s+many\s+|rate\s+|quota\s+)?429(?:$|[\s:)\],."'])/i;
  const contextual429Re =
    /(?:http|status|code|error|too\s+many|rate|quota)[^0-9]{0,16}429(?:$|[\s:)\],."'])|429\s+(?:too\s+many|rate|quota|error|resource)/i;
  const maxScanChars = 2000;
  let rateLimited = false;
  let rateLimitText = null;
  let errorText = null;
  for (const s of alertSelectors) {
    const isStatusOnly = s.includes('[role="status"]');
    try {
      const nodes = root.querySelectorAll(s);
      for (const node of nodes) {
        if (!isVisible(node)) continue;
        const fullTxt = (node.innerText || node.textContent || '').replace(/\s+/g, ' ').trim();
        if (!fullTxt) continue;
        const txt = fullTxt.length > maxScanChars ? fullTxt.slice(0, maxScanChars) : fullTxt;
        const lower = txt.toLowerCase();
        const matches429 = isStatusOnly
          ? contextual429Re.test(lower)
          : http429Re.test(lower);
        if (matches429) {
          rateLimited = true;
          rateLimitText = txt;
          errorText = txt;
          break;
        }
        for (const kw of rateKeywords) {
          if (lower.includes(kw)) {
            rateLimited = true;
            rateLimitText = txt;
            errorText = txt;
            break;
          }
        }
        if (rateLimited) break;
        if (
          !errorText &&
          (lower.includes('error') ||
            lower.includes('failed') ||
            lower.includes('失敗') ||
            lower.includes('エラー'))
        ) {
          errorText = txt;
        }
      }
    } catch (_) {}
    if (rateLimited) break;
  }
  return { rateLimited, rateLimitText, errorText };
}

function detectRateLimitBanner(root = document) {
  return __aiStudioScanErrorBanners(root).rateLimitText;
}
