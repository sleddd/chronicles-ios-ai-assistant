// Smith shell self-test: checks the web platform features Chronicles needs from
// the smith://app origin and reports each result through the bridge
// (diag.report → stdout/os_log with the [SMITH-SELFTEST] prefix).
'use strict';

(() => {
  const resultsList = document.getElementById('results');
  const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.smith;
  const pending = new Map();
  let callCounter = 0;
  const cspViolations = [];

  document.addEventListener('securitypolicyviolation', (event) => {
    cspViolations.push(`${event.violatedDirective} blocked ${event.blockedURI || '(inline)'}`);
  });

  window.__smithReply = (id, reply) => {
    const entry = pending.get(id);
    if (!entry) return;
    pending.delete(id);
    if (reply && reply.error !== undefined) entry.reject(new Error(reply.error));
    else entry.resolve(reply ? reply.result : undefined);
  };
  const receivedEvents = [];
  window.__smithEvent = (name, payload) => { receivedEvents.push({ name, payload }); };

  function callNative(method, params = {}) {
    if (!handler) return Promise.reject(new Error('no smith message handler'));
    callCounter += 1;
    const id = `selftest-${callCounter}`;
    return new Promise((resolve, reject) => {
      pending.set(id, { resolve, reject });
      handler.postMessage({ id, method, params });
      setTimeout(() => {
        if (pending.has(id)) { pending.delete(id); reject(new Error('no reply within 5 s')); }
      }, 5000);
    });
  }

  async function report(name, status, detail = '') {
    const item = document.createElement('li');
    item.className = status;
    item.textContent = `${status.toUpperCase()} ${name}${detail ? ` — ${detail}` : ''}`;
    resultsList.appendChild(item);
    try { await callNative('diag.report', { name, status, detail: String(detail) }); } catch { /* shown on the page */ }
  }

  async function check(name, body) {
    try {
      const outcome = await body();
      const [status, detail] = Array.isArray(outcome) ? outcome : [outcome ? 'pass' : 'fail', ''];
      await report(name, status, detail);
    } catch (error) {
      await report(name, 'fail', `${error && error.name}: ${error && error.message}`);
    }
  }

  const withTimeout = (promise, ms, label) => Promise.race([
    promise,
    new Promise((_, reject) => setTimeout(() => reject(new Error(`${label} timed out after ${ms} ms`)), ms)),
  ]);

  const bytesEqual = (a, b) => a.length === b.length && a.every((value, index) => value === b[index]);

  async function run() {
    const params = new URLSearchParams(location.search);
    await report('environment', 'info',
      `origin=${location.origin} href=${location.href} ua=${navigator.userAgent}`);

    await check('bridge: window.smithNative injected', async () => {
      const info = window.smithNative;
      if (!info) return ['fail', 'missing'];
      return ['pass', JSON.stringify(info)];
    });

    await check('window.isSecureContext', async () => [window.isSecureContext ? 'pass' : 'fail', String(window.isSecureContext)]);

    await check('page CSP: inline script blocked', async () => {
      const ran = window.__inlineScriptRan === true;
      return [ran ? 'fail' : 'pass', ran ? 'inline script RAN (CSP not applied)' : 'inline script did not run'];
    });

    await check('Trusted Types enforced', async () => {
      if (!window.trustedTypes) return ['info', 'window.trustedTypes absent in this WebKit'];
      try {
        document.createElement('div').innerHTML = '<b>x</b>';
        return ['info', 'trustedTypes present but innerHTML string accepted (no enforcement)'];
      } catch (error) {
        return ['pass', `innerHTML with a plain string refused: ${error.name}`];
      }
    });

    await check('crypto.subtle present', async () => [crypto && crypto.subtle ? 'pass' : 'fail', typeof (crypto && crypto.subtle)]);

    await check('crypto.subtle AES-GCM round trip', async () => {
      const key = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']);
      const iv = crypto.getRandomValues(new Uint8Array(12));
      const plain = new TextEncoder().encode('Smith self-test plaintext');
      const sealed = await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, plain);
      const opened = new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-GCM', iv }, key, sealed));
      return [bytesEqual(opened, plain) ? 'pass' : 'fail', `ciphertext ${sealed.byteLength} bytes`];
    });

    await check('crypto.subtle PBKDF2 derive + AES-GCM', async () => {
      const salt = crypto.getRandomValues(new Uint8Array(16));
      const material = await crypto.subtle.importKey('raw', new TextEncoder().encode('correct horse battery staple'),
        'PBKDF2', false, ['deriveKey', 'deriveBits']);
      const started = performance.now();
      const derived = await crypto.subtle.deriveKey({ name: 'PBKDF2', salt, iterations: 600000, hash: 'SHA-256' },
        material, { name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']);
      const elapsed = Math.round(performance.now() - started);
      const iv = crypto.getRandomValues(new Uint8Array(12));
      const plain = new TextEncoder().encode('derived key works');
      const sealed = await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, derived, plain);
      const opened = new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-GCM', iv }, derived, sealed));
      return [bytesEqual(opened, plain) ? 'pass' : 'fail', `600k iterations in ${elapsed} ms`];
    });

    await check('crypto.subtle non-extractable key stays inside', async () => {
      const key = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']);
      try {
        await crypto.subtle.exportKey('raw', key);
        return ['fail', 'exportKey succeeded on a non-extractable key'];
      } catch (error) {
        return ['pass', `extractable=${key.extractable}; exportKey refused (${error.name})`];
      }
    });

    await check('IndexedDB open/write/read (and a CryptoKey stored)', async () => {
      const key = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']);
      const db = await withTimeout(new Promise((resolve, reject) => {
        const request = indexedDB.open('smith-selftest', 1);
        request.onupgradeneeded = () => request.result.createObjectStore('items');
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => reject(request.error);
      }), 5000, 'indexedDB.open');
      const value = { written: Date.now(), key };
      await new Promise((resolve, reject) => {
        const transaction = db.transaction('items', 'readwrite');
        transaction.objectStore('items').put(value, 'probe');
        transaction.oncomplete = resolve;
        transaction.onerror = () => reject(transaction.error);
      });
      const readBack = await new Promise((resolve, reject) => {
        const request = db.transaction('items').objectStore('items').get('probe');
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => reject(request.error);
      });
      db.close();
      const keyOk = readBack && readBack.key instanceof CryptoKey;
      return [readBack && readBack.written === value.written && keyOk ? 'pass' : 'fail',
        `read back ${readBack ? 'ok' : 'nothing'}; CryptoKey survived structured clone: ${keyOk}`];
    });

    await check('navigator.storage.persist', async () => {
      if (!navigator.storage || !navigator.storage.persist) return ['info', 'navigator.storage.persist absent'];
      const persisted = await navigator.storage.persist();
      const estimate = navigator.storage.estimate ? await navigator.storage.estimate() : {};
      return ['info', `persist()=${persisted} quota=${estimate.quota}`];
    });

    await check('navigator.locks (Web Locks)', async () => {
      if (!navigator.locks) return ['fail', 'navigator.locks absent'];
      const got = await navigator.locks.request('smith-selftest', async (lock) => Boolean(lock));
      return [got ? 'pass' : 'fail', 'lock granted and released'];
    });

    await check('localStorage', async () => {
      localStorage.setItem('smith-selftest', 'ok');
      const value = localStorage.getItem('smith-selftest');
      localStorage.removeItem('smith-selftest');
      return [value === 'ok' ? 'pass' : 'fail', `read back ${value}`];
    });

    await check('proxy: GET /api/health', async () => {
      const response = await withTimeout(fetch('/api/health', { headers: { Accept: 'application/json' } }), 10000, 'fetch');
      const text = await response.text();
      return [response.ok ? 'pass' : 'fail', `status ${response.status}; body ${text.slice(0, 120)}`];
    });

    await check('proxy: X-Requested-With and JSON body reach the server (POST /api/beta/apply, invalid on purpose)', async () => {
      // An invalid application: the server checks the header first (403 without it),
      // then the per-IP limit (429), then the body (400 naming what's wrong). Nothing is saved
      const withHeader = await withTimeout(fetch('/api/beta/apply', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Requested-With': 'XMLHttpRequest' },
        body: JSON.stringify({ email: 'not-an-address' }),
      }), 10000, 'fetch');
      const withText = await withHeader.text();
      const without = await withTimeout(fetch('/api/beta/apply', {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}',
      }), 10000, 'fetch');
      const headerArrived = withHeader.status !== 403 && without.status === 403;
      return [headerArrived ? 'pass' : 'fail',
        `with header: ${withHeader.status} ${withText.slice(0, 160)}; without: ${without.status}`];
    });

    await check('proxy: unknown /api path is the server\'s 404 JSON', async () => {
      const response = await fetch('/api/selftest-does-not-exist');
      const text = await response.text();
      return [response.status === 404 ? 'pass' : 'fail', `status ${response.status}; body ${text.slice(0, 80)}`];
    });

    await check('proxy: native cookie round trip', async () => {
      // Only a test echo server answers these; Chronicles has no unauthenticated route that sets a cookie
      const set = await fetch('/api/__echo/set-cookie', { headers: { 'X-Requested-With': 'XMLHttpRequest' } });
      if (set.status === 404) return ['info', 'no unauthenticated Chronicles route sets a cookie; the owner checks sign-in (session cookie) by hand'];
      const echoed = await (await fetch('/api/__echo/headers', { headers: { 'X-Requested-With': 'XMLHttpRequest' } })).json();
      const cookieSent = /smith_selftest=/.test(echoed.headers.cookie || '');
      const visibleToJs = /smith_selftest/.test(document.cookie);
      const setCookieVisible = set.headers.get('set-cookie') !== null;
      return [cookieSent && !visibleToJs && !setCookieVisible ? 'pass' : 'fail',
        `cookie sent back by the native jar: ${cookieSent}; in document.cookie: ${visibleToJs}; Set-Cookie visible: ${setCookieVisible}; server saw x-requested-with=${echoed.headers['x-requested-with']} origin=${echoed.headers.origin} body-check=${echoed.method}`];
    });

    await check('proxy: request body bytes intact (echo server only)', async () => {
      const payload = new Uint8Array(300000).map((_, index) => index % 251);
      const response = await fetch('/api/__echo/body', { method: 'POST', headers: { 'Content-Type': 'application/octet-stream' }, body: payload });
      if (response.status === 404) return ['info', 'skipped against Chronicles'];
      const echoed = await response.json();
      return [echoed.length === payload.length && echoed.sum === payload.reduce((a, b) => a + b, 0) ? 'pass' : 'fail',
        `sent ${payload.length}, server got ${echoed.length}`];
    });

    await check('proxy: same-server redirect followed (echo server only)', async () => {
      const response = await fetch('/api/__echo/redirect', { headers: { 'X-Requested-With': 'XMLHttpRequest' } });
      if (response.status === 404) return ['info', 'skipped against Chronicles'];
      const echoed = await response.json();
      return [response.status === 200 && echoed.path === '/api/__echo/headers' ? 'pass' : 'fail',
        `status ${response.status}; ended at ${echoed.path}; x-requested-with kept: ${echoed.headers['x-requested-with']}`];
    });

    await check('proxy: aborted request is stopped cleanly (echo server only)', async () => {
      const controller = new AbortController();
      const slow = fetch('/api/__echo/slow', { signal: controller.signal });
      setTimeout(() => controller.abort(), 300);
      let aborted = false;
      try {
        const response = await slow;
        if (response.status === 404) return ['info', 'skipped against Chronicles'];
        await response.text();
      } catch (error) {
        aborted = error.name === 'AbortError';
      }
      await new Promise((resolve) => setTimeout(resolve, 3500));
      const after = await fetch('/api/health');
      return [aborted && after.ok ? 'pass' : 'fail', `aborted: ${aborted}; the app kept working after the server answered late: ${after.ok}`];
    });

    await check('cross-origin: https://api.anthropic.com/v1/models without a key', async () => {
      try {
        const response = await withTimeout(fetch('https://api.anthropic.com/v1/models', {
          headers: { 'anthropic-version': '2023-06-01', 'anthropic-dangerous-direct-browser-access': 'true' },
        }), 15000, 'fetch');
        const text = await response.text();
        return [response.status === 401 ? 'pass' : 'info', `status ${response.status} (CORS readable); body ${text.slice(0, 120)}`];
      } catch (error) {
        return ['fail', `${error.name}: ${error.message}; CSP violations: ${cspViolations.join(' | ') || 'none'}`];
      }
    });

    await check('cross-origin: a host outside connect-src is blocked (https://example.com)', async () => {
      try {
        await withTimeout(fetch('https://example.com/'), 10000, 'fetch');
        return ['fail', 'fetch to example.com succeeded (connect-src not enforced)'];
      } catch (error) {
        return ['pass', `${error.name}; violations: ${cspViolations.slice(-1)[0] || 'none reported'}`];
      }
    });

    await check('getUserMedia({audio:true})', async () => {
      const available = Boolean(navigator.mediaDevices && navigator.mediaDevices.getUserMedia);
      if (!available) return ['fail', 'navigator.mediaDevices.getUserMedia absent'];
      if (params.get('mic') !== '1') return ['pass', 'available (not called; launch with -selftestMic to call it)'];
      const stream = await withTimeout(navigator.mediaDevices.getUserMedia({ audio: true }), 15000, 'getUserMedia');
      const tracks = stream.getAudioTracks().map((track) => track.label || track.kind);
      stream.getTracks().forEach((track) => track.stop());
      return ['pass', `got an audio stream: ${tracks.join(', ')}`];
    });

    await check('MediaRecorder', async () => [typeof MediaRecorder === 'function' ? 'pass' : 'info', String(typeof MediaRecorder)]);

    await check('Web Speech API (SpeechRecognition)', async () => {
      const present = 'SpeechRecognition' in window || 'webkitSpeechRecognition' in window;
      return ['info', present ? 'present' : 'absent (expected: speech.* goes through the bridge)'];
    });

    await check('speechSynthesis voices', async () => {
      if (!window.speechSynthesis) return ['info', 'speechSynthesis absent'];
      const voices = speechSynthesis.getVoices();
      return ['info', `speechSynthesis present, ${voices.length} voices listed now`];
    });

    await check('Web Audio (AudioContext), for spoken replies', async () => {
      const Ctor = window.AudioContext || window.webkitAudioContext;
      if (!Ctor) return ['fail', `AudioContext ${typeof window.AudioContext}, webkitAudioContext ${typeof window.webkitAudioContext}`];
      const context = new Ctor();
      const state = context.state;
      await context.close().catch(() => {});
      return ['pass', `constructed; state ${state}`];
    });

    await check('navigator.serviceWorker', async () => {
      const present = 'serviceWorker' in navigator;
      return ['info', present ? 'present (the app build must not register one)' : 'absent on this origin (the app build must not register one)'];
    });

    await check('WebAuthn (PublicKeyCredential)', async () => {
      if (!window.PublicKeyCredential) return ['info', 'absent'];
      let platform = 'unknown';
      try { platform = String(await PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable()); } catch (error) { platform = error.name; }
      return ['info', `present; platform authenticator available: ${platform} (passkeys need an https RP ID; the app uses Face ID via the bridge)`];
    });

    await check('bridge: nav.setRoute', async () => {
      const result = await callNative('nav.setRoute', { route: '/journal' });
      return ['pass', JSON.stringify(result)];
    });

    await check('bridge: haptics.play', async () => {
      const result = await callNative('haptics.play', { style: 'light' });
      return ['pass', JSON.stringify(result)];
    });

    const info = window.smithNative || { platform: '?', features: [] };
    const isMac = info.platform === 'macos';

    await check('bridge: features list what this platform offers', async () => {
      const features = info.features || [];
      const expected = ['biometric', 'reminders', 'share', 'links', 'audio'];
      if (!isMac) expected.push('haptics');
      if (info.platform === 'ios' || info.platform === 'ipados') expected.push('tabs');
      const missing = expected.filter((name) => !features.includes(name));
      const wrong = [];
      if (isMac && features.includes('health')) wrong.push('health on the Mac');
      if (info.platform === 'macos' && features.includes('tabs')) wrong.push('tabs on the Mac');
      return [missing.length === 0 && wrong.length === 0 ? 'pass' : 'fail',
        `${features.join(', ')}${missing.length ? `; missing ${missing.join(', ')}` : ''}${wrong.length ? `; ${wrong.join(', ')}` : ''}`];
    });

    await check('bridge: biometric.status', async () => {
      const status = await callNative('biometric.status');
      const shaped = typeof status.available === 'boolean' && typeof status.enrolled === 'boolean'
        && ['faceID', 'touchID', 'none'].includes(status.kind);
      return [shaped ? 'pass' : 'fail', JSON.stringify(status)];
    });

    await check('bridge: reminders.permission', async () => {
      const permission = await callNative('reminders.permission');
      return [['granted', 'denied', 'notDetermined'].includes(permission) ? 'pass' : 'fail', JSON.stringify(permission)];
    });

    await check('bridge: health.status', async () => {
      const status = await callNative('health.status');
      const shaped = typeof status.available === 'boolean' && typeof status.authorized === 'boolean';
      const macRight = !isMac || status.available === false;
      const featureRight = status.available === (info.features || []).includes('health');
      return [shaped && macRight && featureRight ? 'pass' : 'fail', JSON.stringify(status)];
    });

    await check('bridge: health.readDays', async () => {
      const today = new Date();
      const day = `${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, '0')}-${String(today.getDate()).padStart(2, '0')}`;
      try {
        const days = await callNative('health.readDays', { from: day, to: day });
        return [Array.isArray(days) && !isMac ? 'pass' : 'fail', `${days.length} day(s) with figures`];
      } catch (error) {
        return [isMac ? 'pass' : 'fail', error.message];
      }
    });

    await check('bridge: health.readDays refuses a malformed range', async () => {
      try {
        await callNative('health.readDays', { from: '2026-02-30', to: '2026-03-01' });
        return ['fail', 'answered with a result'];
      } catch (error) {
        return ['pass', error.message];
      }
    });

    await check('bridge: speech.start then speech.stop', async () => {
      if (!(info.features || []).includes('speech')) {
        try {
          await callNative('speech.start');
          return ['fail', 'started without the speech feature'];
        } catch (error) {
          return ['pass', `not offered here; start answered: ${error.message}`];
        }
      }
      let started;
      try {
        started = await callNative('speech.start');
      } catch (error) {
        // Without permission (the self-test never prompts) or a microphone: a clean error
        return ['pass', `start answered with an error: ${error.message}`];
      }
      await new Promise((resolve) => setTimeout(resolve, 800));
      const stopped = await callNative('speech.stop');
      const errors = receivedEvents.filter((event) => event.name === 'speech.error');
      return [stopped && stopped.stopped === true ? 'pass' : 'fail',
        `started ${JSON.stringify(started)}; stopped ${JSON.stringify(stopped)}; errors ${errors.length}`];
    });

    await check('scheme handler: a nested client route gets index.html', async () => {
      const response = await fetch('/topics/12');
      const text = await response.text();
      return [response.ok && /<html/i.test(text) ? 'pass' : 'fail', `status ${response.status}; ${response.headers.get('content-type')}`];
    });

    await check('bridge: unknown method answers with an error', async () => {
      try {
        await callNative('nope.nothing');
        return ['fail', 'answered with a result'];
      } catch (error) {
        return ['pass', error.message];
      }
    });

    await report('csp violations seen', 'info', cspViolations.join(' | ') || 'none');
    await report('done', 'info', 'self-test finished');
  }

  run();
})();
