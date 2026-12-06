// SHEET MASTER 無料体験の中継サーバー(v5.0.0)
//
// ・アプリを入れた人が、最初の数回だけ「アプリ作者のClaudeのキー」で読み取れるようにする。
// ・キーはこのサーバー(Google Cloud の Secret Manager)の中にだけあり、iPhoneには届かない。
// ・端末ごとの回数は Firestore に記録し、使い切った端末には Apple の DeviceCheck で印を付ける
//   (アプリを消して入れ直しても、無料分は増えない)。
// ・外部のパッケージは使わない(Node 20 以上の標準機能だけ)。
//
// 環境変数
//   ANTHROPIC_API_KEY   … アプリ作者の Claude のキー(Secret Manager から渡す)
//   SESSION_SECRET      … 読み取り用の合言葉を作るための秘密の文字列(Secret Manager から渡す)
//   DC_PRIVATE_KEY      … Apple DeviceCheck の秘密鍵(.p8 の中身。Secret Manager から渡す)
//   DC_KEY_ID / DC_TEAM_ID … DeviceCheck の鍵の ID と Apple の Team ID
//   TRIAL_SESSIONS      … 1台あたりの無料の読み取り回数(標準 8。アプリ側の「無料で作れる図面」は5件)
//   GOOGLE_CLOUD_PROJECT … Firestore のあるプロジェクト(Cloud Run が自動で入れる)
//   SKIP_DEVICECHECK=1  … 試験用。DeviceCheck を確かめない(本番では使わない)
//   DAILY_LIMIT_USD     … v5.0.64: 1日(日本時間)の費用の上限(ドル。標準 5 = 約750円)。超えたらその日は受付を止める
//   MONTHLY_LIMIT_USD   … v5.0.64: 1か月の費用の上限(ドル。標準 50 = 約7,500円)。超えたらその月は受付を止める
import http from 'node:http';
import crypto from 'node:crypto';

const port = Number(process.env.PORT || 8080);
const TRIAL_SESSIONS = Number(process.env.TRIAL_SESSIONS || 8);
const SESSION_MINUTES = 30;          // 1回の合言葉が使える時間
const CALLS_PER_SESSION = 20;        // 1回の合言葉で送れる回数(読み直し・確認の送り直しを含む)
const MAX_BODY = 25 * 1024 * 1024;   // 写真を含む1回の送信の上限
const MAX_TOKENS = 32000;            // 1回の答えの長さの上限(費用の上限)
const ALLOWED_MODELS = new Set(['claude-sonnet-5-5', 'claude-haiku-5-5']);
const DEFAULT_MODEL = 'claude-sonnet-5-5'; // 体験中は Opus を使わない(費用を抑える)
const DAILY_LIMIT_USD = Number(process.env.DAILY_LIMIT_USD || 5);
const MONTHLY_LIMIT_USD = Number(process.env.MONTHLY_LIMIT_USD || 50);

const json = (res, status, obj) => {
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
  res.end(JSON.stringify(obj));
};

async function readBody(req, limit) {
  let size = 0;
  const chunks = [];
  for await (const c of req) {
    size += c.length;
    if (size > limit) throw new Error('too_large');
    chunks.push(c);
  }
  return Buffer.concat(chunks);
}

const b64url = buf => Buffer.from(buf).toString('base64').replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');
const fromB64url = s => Buffer.from(s.replace(/-/g, '+').replace(/_/g, '/'), 'base64');

// ---------- 読み取り用の合言葉(セッション) ----------
function sessionSecret() {
  const s = process.env.SESSION_SECRET;
  if (!s || s.length < 16) throw new Error('SESSION_SECRET is not configured');
  return s;
}
export function makeSession(installId, now = Date.now()) {
  const payload = b64url(JSON.stringify({ i: installId, e: now + SESSION_MINUTES * 60000, n: crypto.randomUUID() }));
  const sig = b64url(crypto.createHmac('sha256', sessionSecret()).update(payload).digest());
  return `${payload}.${sig}`;
}
export function readSession(token, now = Date.now()) {
  if (typeof token !== 'string' || token.length > 600) return null;
  const [payload, sig] = token.split('.');
  if (!payload || !sig) return null;
  const expect = b64url(crypto.createHmac('sha256', sessionSecret()).update(payload).digest());
  const a = Buffer.from(sig), b = Buffer.from(expect);
  if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) return null;
  let data;
  try { data = JSON.parse(fromB64url(payload).toString('utf8')); } catch { return null; }
  if (!data || typeof data.e !== 'number' || data.e < now) return null;
  return data;
}
const sessionCalls = new Map(); // 合言葉ごとの送信回数(1台のサーバーで動かす前提)
function countCall(token) {
  const n = (sessionCalls.get(token) || 0) + 1;
  sessionCalls.set(token, n);
  if (sessionCalls.size > 5000) { // 古いものを捨てる
    for (const k of sessionCalls.keys()) { sessionCalls.delete(k); if (sessionCalls.size < 2500) break; }
  }
  return n;
}

// ---------- Apple DeviceCheck ----------
function deviceCheckJWT() {
  const keyId = process.env.DC_KEY_ID, teamId = process.env.DC_TEAM_ID, pem = process.env.DC_PRIVATE_KEY;
  if (!keyId || !teamId || !pem) throw new Error('DeviceCheck is not configured');
  const header = b64url(JSON.stringify({ alg: 'ES256', kid: keyId }));
  const body = b64url(JSON.stringify({ iss: teamId, iat: Math.floor(Date.now() / 1000) }));
  const sig = crypto.sign('sha256', Buffer.from(`${header}.${body}`),
    { key: pem.replace(/\\n/g, '\n'), dsaEncoding: 'ieee-p1363' });
  return `${header}.${body}.${b64url(sig)}`;
}
async function deviceCheck(path, deviceToken, development, extra = {}) {
  const host = development ? 'https://api.development.devicecheck.apple.com' : 'https://api.devicecheck.apple.com';
  const r = await fetch(`${host}/v1/${path}`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${deviceCheckJWT()}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ device_token: deviceToken, transaction_id: crypto.randomUUID(), timestamp: Date.now(), ...extra }),
    signal: AbortSignal.timeout(15000)
  });
  const text = await r.text();
  return { status: r.status, text };
}
/** 本物の iPhone のアプリからか確かめ、使い切りの印(bit0)が付いているかを返す */
async function checkDevice(deviceToken, development) {
  if (process.env.SKIP_DEVICECHECK === '1') return { ok: true, exhausted: false };
  if (typeof deviceToken !== 'string' || deviceToken.length < 20 || deviceToken.length > 10000) return { ok: false };
  const q = await deviceCheck('query_two_bits', deviceToken, development);
  if (q.status !== 200) return { ok: false };
  if (q.text.includes('Failed to find bit state')) return { ok: true, exhausted: false };
  try { return { ok: true, exhausted: JSON.parse(q.text).bit0 === true }; } catch { return { ok: true, exhausted: false }; }
}
async function markDeviceExhausted(deviceToken, development) {
  if (process.env.SKIP_DEVICECHECK === '1') return;
  try { await deviceCheck('update_two_bits', deviceToken, development, { bit0: true, bit1: false }); } catch {}
}

// ---------- Firestore(端末ごとの使った回数) ----------
const memoryCounts = new Map(); // Firestore が使えない試験用
async function googleToken() {
  const r = await fetch('http://metadata.google.internal/computeMetadata/v1/instance/service-account/token',
    { headers: { 'Metadata-Flavor': 'Google' }, signal: AbortSignal.timeout(5000) });
  if (!r.ok) throw new Error('no_google_token');
  return (await r.json()).access_token;
}
function docURL(installId) {
  const project = process.env.GOOGLE_CLOUD_PROJECT;
  return `https://firestore.googleapis.com/v1/projects/${project}/databases/(default)/documents/trialInstalls/${installId}`;
}
async function getUsed(installId) {
  if (process.env.MEMORY_STORE === '1') return memoryCounts.get(installId) || 0;
  const r = await fetch(docURL(installId), { headers: { Authorization: `Bearer ${await googleToken()}` } });
  if (r.status === 404) return 0;
  if (!r.ok) throw new Error('firestore_read_failed');
  const doc = await r.json();
  return Number(doc.fields?.used?.integerValue || 0);
}
async function setUsed(installId, used) {
  if (process.env.MEMORY_STORE === '1') { memoryCounts.set(installId, used); return; }
  const url = docURL(installId) + '?updateMask.fieldPaths=used&updateMask.fieldPaths=updated';
  const r = await fetch(url, {
    method: 'PATCH',
    headers: { Authorization: `Bearer ${await googleToken()}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ fields: { used: { integerValue: String(used) }, updated: { timestampValue: new Date().toISOString() } } })
  });
  if (!r.ok) throw new Error('firestore_write_failed');
}
// 同じ端末から同時に来ても数え間違えないよう、端末ごとに順番に処理する
const locks = new Map();
async function withLock(key, fn) {
  const prev = locks.get(key) || Promise.resolve();
  let release;
  const next = new Promise(r => (release = r));
  locks.set(key, prev.then(() => next));
  await prev;
  try { return await fn(); } finally { release(); if (locks.get(key) === next) locks.delete(key); }
}

const validInstall = id => typeof id === 'string' && /^[A-Za-z0-9-]{16,64}$/.test(id);

// ---------- v5.0.64 費用の上限(1日・1か月) ----------
// Claude の答えに付いてくる使用量(usage)から費用を計算し、Firestore の trialBudget に日ごと・月ごとに足していく。
// 上限を超えたら、新しい受付も中継も止める(個人のカードの請求が膨らまないように)。
// 料金表(1Mトークンあたりのドル)。アプリの CostRates と同じ。わからないモデルは高めに見積もる
function rates(model) {
  const m = String(model || '');
  if (m.includes('haiku')) return { input: 0.10, output: 0.50, write5m: 0.125, write1h: 0.20, read: 0.01 };
  if (m.includes('sonnet')) return { input: 2, output: 10, write5m: 2.5, write1h: 4, read: 0.20 };
  return { input: 5, output: 25, write5m: 6.25, write1h: 10, read: 0.50 };
}
export function usageUSD(model, u) {
  if (!u) return 0;
  const r = rates(model);
  const cc = u.cache_creation || {};
  const w5 = cc.ephemeral_5m_input_tokens ?? (cc.ephemeral_1h_input_tokens == null ? (u.cache_creation_input_tokens || 0) : 0);
  const w1 = cc.ephemeral_1h_input_tokens || 0;
  return ((u.input_tokens || 0) * r.input + (u.output_tokens || 0) * r.output + w5 * r.write5m + w1 * r.write1h
    + (u.cache_read_input_tokens || 0) * r.read) / 1e6;
}
/** 答え(少しずつ届く形・まとめて届く形のどちらでも)から使用量を取り出す */
export function usageFromResponse(text) {
  let usage = null;
  const merge = u => { if (u) usage = { ...(usage || {}), ...Object.fromEntries(Object.entries(u).filter(([, v]) => v != null)) }; };
  if (text.trimStart().startsWith('{')) {
    try { merge(JSON.parse(text).usage); } catch {}
    return usage;
  }
  for (const line of text.split('\n')) {
    if (!line.startsWith('data:')) continue;
    try {
      const ev = JSON.parse(line.slice(5).trim());
      if (ev.type === 'message_start') merge(ev.message?.usage);
      else if (ev.type === 'message_delta') merge(ev.usage);
    } catch {}
  }
  return usage;
}
function jstKeys(now = Date.now()) {
  const d = new Date(now + 9 * 3600 * 1000).toISOString(); // 日本時間
  return { day: 'day-' + d.slice(0, 10).replace(/-/g, ''), month: 'month-' + d.slice(0, 7).replace(/-/g, '') };
}
const memorySpend = new Map();
let spendCache = { at: 0, day: 0, month: 0, keys: null };
function budgetURL(id) {
  const project = process.env.GOOGLE_CLOUD_PROJECT;
  return `https://firestore.googleapis.com/v1/projects/${project}/databases/(default)/documents/trialBudget/${id}`;
}
async function readSpend(id) {
  if (process.env.MEMORY_STORE === '1') return memorySpend.get(id) || 0;
  const r = await fetch(budgetURL(id), { headers: { Authorization: `Bearer ${await googleToken()}` } });
  if (r.status === 404) return 0;
  if (!r.ok) throw new Error('firestore_read_failed');
  const f = (await r.json()).fields?.usd;
  return Number(f?.doubleValue ?? f?.integerValue ?? 0);
}
export async function currentSpend(force = false) {
  const keys = jstKeys();
  if (!force && spendCache.keys?.day === keys.day && Date.now() - spendCache.at < 30000) return spendCache;
  const [day, month] = await Promise.all([readSpend(keys.day), readSpend(keys.month)]);
  spendCache = { at: Date.now(), day, month, keys };
  return spendCache;
}
export async function addSpend(usd) {
  if (!(usd > 0)) return;
  const keys = jstKeys();
  if (spendCache.keys?.day === keys.day) { spendCache.day += usd; spendCache.month += usd; }
  if (process.env.MEMORY_STORE === '1') {
    for (const k of [keys.day, keys.month]) memorySpend.set(k, (memorySpend.get(k) || 0) + usd);
    return;
  }
  const project = process.env.GOOGLE_CLOUD_PROJECT;
  const base = `projects/${project}/databases/(default)/documents/trialBudget/`;
  // increment は書類が無ければ作って足す(同時に来ても数え間違えない)
  const writes = [keys.day, keys.month].map(id => ({
    transform: { document: base + id, fieldTransforms: [{ fieldPath: 'usd', increment: { doubleValue: usd } }] }
  }));
  const r = await fetch(`https://firestore.googleapis.com/v1/projects/${project}/databases/(default)/documents:commit`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${await googleToken()}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ writes })
  });
  if (!r.ok) console.error('budget write failed', r.status);
}
/** 上限を超えていたら理由を返す(超えていなければ null) */
export async function overBudget() {
  let s;
  try { s = await currentSpend(); } catch { return null; } // 読めないときは止めない(記録は中継のあとで足す)
  if (s.day >= DAILY_LIMIT_USD) return 'day';
  if (s.month >= MONTHLY_LIMIT_USD) return 'month';
  return null;
}
const pausedMessage = why => why === 'day'
  ? '無料体験の本日の受付は終了しました。明日もう一度お試しください(「Claudeに送る指示文をコピー」からチャットで読む方法は今も使えます)。'
  : '無料体験の今月の受付は終了しました。来月もう一度お試しください(「Claudeに送る指示文をコピー」からチャットで読む方法は今も使えます)。';

// ---------- 受付 ----------
async function trialStatus(req, res) {
  let p;
  try { p = JSON.parse((await readBody(req, 20000)).toString('utf8')); } catch { return json(res, 400, { error: 'bad_request' }); }
  if (!validInstall(p.installId)) return json(res, 400, { error: 'bad_install_id' });
  const used = await getUsed(p.installId);
  return json(res, 200, { used, limit: TRIAL_SESSIONS, remaining: Math.max(0, TRIAL_SESSIONS - used) });
}

async function trialStart(req, res) {
  let p;
  try { p = JSON.parse((await readBody(req, 20000)).toString('utf8')); } catch { return json(res, 400, { error: 'bad_request' }); }
  if (!validInstall(p.installId)) return json(res, 400, { error: 'bad_install_id' });
  // v5.0.64: 費用の上限を超えていたら、回数を使わずに断る
  const over = await overBudget();
  if (over) return json(res, 503, { error: 'trial_paused', reason: over, message: pausedMessage(over) });
  const dev = p.development === true;
  const device = await checkDevice(p.deviceToken, dev);
  if (!device.ok) return json(res, 403, { error: 'device_check_failed' });
  if (device.exhausted) return json(res, 402, { error: 'trial_used_up', remaining: 0 });
  return withLock(p.installId, async () => {
    const used = await getUsed(p.installId);
    if (used >= TRIAL_SESSIONS) {
      await markDeviceExhausted(p.deviceToken, dev);
      return json(res, 402, { error: 'trial_used_up', remaining: 0 });
    }
    const now = used + 1;
    await setUsed(p.installId, now);
    if (now >= TRIAL_SESSIONS) await markDeviceExhausted(p.deviceToken, dev);
    return json(res, 200, { session: makeSession(p.installId), remaining: TRIAL_SESSIONS - now, minutes: SESSION_MINUTES });
  });
}

/** Claude へ中継する(答えは少しずつ届く形のまま、そのままアプリへ流す) */
async function relayMessages(req, res) {
  const key = process.env.ANTHROPIC_API_KEY;
  if (!key) return json(res, 503, { type: 'error', error: { type: 'server_not_configured', message: 'trial server is not configured' } });
  const token = req.headers['x-trial-session'];
  const session = readSession(token);
  if (!session) return json(res, 401, { type: 'error', error: { type: 'trial_session_invalid', message: '無料体験の受付の期限が切れました。もう一度読み取ってください' } });
  const over = await overBudget();
  if (over) {
    return json(res, 503, { type: 'error', error: { type: 'trial_paused', message: pausedMessage(over) } });
  }
  if (countCall(token) > CALLS_PER_SESSION) {
    return json(res, 429, { type: 'error', error: { type: 'trial_session_limit', message: '無料体験の1回分の送信回数を超えました' } });
  }
  let body;
  try { body = JSON.parse((await readBody(req, MAX_BODY)).toString('utf8')); } catch {
    return json(res, 400, { type: 'error', error: { type: 'invalid_request_error', message: 'bad body or too large' } });
  }
  // 費用の上限: モデルと長さを決める
  if (!ALLOWED_MODELS.has(body.model)) body.model = DEFAULT_MODEL;
  if (typeof body.max_tokens !== 'number' || body.max_tokens > MAX_TOKENS) body.max_tokens = MAX_TOKENS;
  if (body.output_config && body.output_config.effort === 'high') body.output_config.effort = 'medium';
  let upstream;
  try {
    upstream = await fetch((process.env.ANTHROPIC_BASE || 'https://api.anthropic.com') + '/v1/messages', {
      method: 'POST',
      headers: { 'x-api-key': key, 'anthropic-version': '2023-06-01', 'content-type': 'application/json' },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(600000)
    });
  } catch {
    return json(res, 502, { type: 'error', error: { type: 'upstream_unreachable', message: 'Claude に届きませんでした' } });
  }
  res.writeHead(upstream.status, {
    'Content-Type': upstream.headers.get('content-type') || 'application/json',
    'Cache-Control': 'no-store'
  });
  if (!upstream.body) return res.end();
  // v5.0.64: 流しながら答えを控えておき、終わったら使用量から費用を足す
  const dec = new TextDecoder();
  let text = '';
  try {
    for await (const chunk of upstream.body) {
      res.write(chunk);
      if (text.length < 4_000_000) text += dec.decode(chunk, { stream: true });
    }
  } catch {}
  res.end();
  try { await addSpend(usageUSD(body.model, usageFromResponse(text))); } catch (e) { console.error('budget', e); }
}

export const server = http.createServer(async (req, res) => {
  try {
    if (req.method === 'GET' && req.url === '/health') return json(res, 200, { ok: true, service: 'sheet-master-trial-relay', trialSessions: TRIAL_SESSIONS, dailyLimitUSD: DAILY_LIMIT_USD, monthlyLimitUSD: MONTHLY_LIMIT_USD });
    if (req.method === 'POST' && req.url === '/v1/trial/status') return await trialStatus(req, res);
    if (req.method === 'POST' && req.url === '/v1/trial/start') return await trialStart(req, res);
    if (req.method === 'POST' && req.url === '/v1/messages') return await relayMessages(req, res);
    return json(res, 404, { error: 'not_found' });
  } catch (e) {
    if (!res.headersSent) return json(res, 500, { error: 'server_error' });
    res.end();
  }
});

if (process.env.NO_LISTEN !== '1') server.listen(port, '0.0.0.0');
