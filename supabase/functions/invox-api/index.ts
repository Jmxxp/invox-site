import { createClient } from 'npm:@supabase/supabase-js@2.119.0';

const UPLOAD_LIMIT = 1.5 * 1024 * 1024 * 1024;
const DEFAULT_UPLOAD_LIMIT = 50 * 1024 * 1024;
const PART_LIMIT = 20 * 1024 * 1024;
const PART_BUCKET = 'invox-installer-parts';
const DEFAULT_STORAGE_BUDGET = 1000000000;
const SHA256 = /^[a-f0-9]{64}$/;
const MAX_BODY = 32 * 1024;
const BODY_TIMEOUT_MS = 5000;
const BACKEND_TIMEOUT_MS = 15000;
const MAX_ACTIVE_REQUESTS = 64;
const BUCKET = 'invox-installers';
const PLATFORMS = ['windows', 'macos', 'android'];
const EXTENSIONS = { windows: ['exe', 'msi', 'zip'], macos: ['dmg', 'pkg', 'zip'], android: ['apk'] };
const VERSION = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-(?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*)(?:\.(?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*))*)?(?:\+[0-9a-zA-Z-]+(?:\.[0-9a-zA-Z-]+)*)?$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const INSTALLATION_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const DOWNLOAD_TOKEN = /^[a-f0-9]{64}$/;
const ACCESS_CODE = /^(?:[A-Z0-9]{6}|INVOX-[A-F0-9]{64})$/;
const SHORT_CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const SETTINGS_COLUMNS = 'visibility,download_password_hash,download_universal_enabled,download_access_generation,download_mode_generation,version,release_notes,updated_at';
const INSTALLER_COLUMNS = 'platform,path,file_name,size,version,updated_at,multipart_upload_id,sha256,current_history_id';
const ADMIN_COLUMNS = 'email,username,user_id,enabled';
const FEEDBACK_COLUMNS = 'id,name,contact,message,kind,source,status,note,created_at,updated_at';
const ANNOUNCEMENT_COLUMNS = 'id,title,message,active,published_at,updated_at';
const COSMETIC_ID = /^[a-z][a-z0-9_-]{0,79}$/;
const COSMETIC_SLOTS = ['shirt', 'outer', 'pants', 'shoes', 'back', 'head', 'face', 'ears', 'weapon_finish', 'knife_shape', 'outfits', 'profile_icon', 'profile_banner'];
const COSMETIC_RARITIES = ['common', 'uncommon', 'rare', 'epic', 'legendary'];
const COSMETIC_SOURCES = ['starter', 'store', 'achievement', 'event'];
const MAX_COSMETICS = 2048;
const REWARD_CODE = /^[A-Z0-9][A-Z0-9_-]{3,31}$/;
const MAX_REWARD_COINS = 1000000;
const MAX_PLAYER_COINS = 2000000000;
const STORE_OFFER_LIMIT = 128;
const STORE_OFFER_ITEMS = 20;
const CALENDAR_DATE = /^\d{4}-\d{2}-\d{2}$/;
const ISO_TIMESTAMP = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$/;
const MAX_WISHLIST = 2048;
const BIRTHDAY_MONTH_LENGTHS = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
const BIRTHDAY_ADMIN_ACTIONS = [
  'admin-birthday-settings', 'admin-birthday-settings-set',
  'admin-player-birthday', 'admin-player-birthday-set',
];
const EPIC_ISSUERS = [
  'https://api.epicgames.dev/epic/oauth/v1',
  'https://api.epicgames.dev/epic/oauth/v2',
];
const EPIC_ACCOUNT_ID = /^[a-f0-9]{32}$/;
const EPIC_KEY_ID = /^[A-Za-z0-9_-]{1,128}$/;
const EPIC_JWKS_TTL_MS = 10 * 60 * 1000;
const EPIC_JWKS_REFRESH_MS = 15000;
const EPIC_JWKS_TIMEOUT_MS = 4000;
const EPIC_CLOCK_SKEW_SECONDS = 30;

const SAFE_FAULTS = new WeakSet();
function fault(code, message, status = 400) {
  const error = Object.assign(new Error(message), { code, status });
  SAFE_FAULTS.add(error);
  return error;
}
function unavailable() { return fault('offline', 'Serviço temporariamente indisponível. Tente novamente.', 503); }
function invalidInput() { return fault('invalid_input', 'Confira os dados informados e tente novamente.'); }
function invalidPlayerSession() { return fault('invalid_session', 'A sessão Epic não pôde ser validada. Entre novamente com a Epic Games.', 401); }
function resultData(result) { if (result.error || result.data == null) throw unavailable(); return result.data; }
function normalizedRewardCode(value) {
  if (typeof value !== 'string' || value.length > 96 || !/^[\x00-\x7f]+$/.test(value)) throw invalidInput();
  const code = value.trim().toUpperCase();
  if (!REWARD_CODE.test(code)) throw invalidInput();
  return code;
}
function integerInRange(value, min, max) {
  return Number.isSafeInteger(value) && value >= min && value <= max;
}
function optionalUuid(value) { return value === null || (typeof value === 'string' && UUID.test(value)); }
function validTimestamp(value) {
  return typeof value === 'string' && value.length <= 35 && Number.isFinite(Date.parse(value));
}
function optionalStoreDate(value) {
  return value === null || (validTimestamp(value) && ISO_TIMESTAMP.test(value));
}
function validBirthdayDate(day, month) {
  return integerInRange(month, 1, 12) && integerInRange(day, 1, BIRTHDAY_MONTH_LENGTHS[month - 1]);
}
function nullableBirthdayDate(day, month) {
  return (day === null && month === null) || validBirthdayDate(day, month);
}
function birthdaySettingsOutput(settings) {
  if (!settings || typeof settings.enabled !== 'boolean'
    || !integerInRange(settings.coins, settings.enabled ? 1 : 0, MAX_REWARD_COINS)) throw unavailable();
  return { enabled: settings.enabled, coins: settings.coins };
}
function birthdayDateOutput(birthday) {
  if (!birthday || !nullableBirthdayDate(birthday.day, birthday.month)
    || typeof birthday.locked !== 'boolean' || typeof birthday.claimedThisYear !== 'boolean') throw unavailable();
  return { day: birthday.day, month: birthday.month, locked: birthday.locked, claimed: birthday.claimedThisYear };
}
function validStoreItemIds(value) {
  return Array.isArray(value) && value.length > 0 && value.length <= STORE_OFFER_ITEMS
    && value.every(validCosmeticId) && new Set(value).size === value.length;
}
function commercePriceOutput(value) {
  if (!validCosmeticId(value?.itemId) || typeof value.visible !== 'boolean'
    || (value.price === null ? value.visible : !integerInRange(value.price, 0, MAX_REWARD_COINS))) throw unavailable();
  return { itemId: value.itemId, price: value.price, visible: value.visible };
}
function commerceOfferOutput(value) {
  if (!value || typeof value.id !== 'string' || !UUID.test(value.id) || !boundedText(value.title, 96) || !value.title.trim()
    || !['bundle', 'promotion'].includes(value.kind) || !validStoreItemIds(value.itemIds)
    || !integerInRange(value.price, 0, MAX_REWARD_COINS) || typeof value.active !== 'boolean'
    || !optionalStoreDate(value.startsAt) || !optionalStoreDate(value.endsAt)) throw unavailable();
  return { id: value.id, title: value.title, kind: value.kind, itemIds: value.itemIds, price: value.price,
    active: value.active, startsAt: value.startsAt, endsAt: value.endsAt };
}
function dailyRewardOutput(value) {
  if (!value || typeof value.enabled !== 'boolean' || !integerInRange(value.coins, 0, MAX_REWARD_COINS)
    || (value.itemId !== null && !validCosmeticId(value.itemId))) throw unavailable();
  return { enabled: value.enabled, coins: value.coins, itemId: value.itemId };
}
function commerceStateOutput(data, offerLimit = STORE_OFFER_LIMIT) {
  if (!Array.isArray(data.prices) || data.prices.length > MAX_COSMETICS
    || !Array.isArray(data.offers) || data.offers.length > offerLimit) throw unavailable();
  const prices = data.prices.map(commercePriceOutput);
  const offers = data.offers.map(commerceOfferOutput);
  if (new Set(prices.map(row => row.itemId)).size !== prices.length
    || new Set(offers.map(row => row.id)).size !== offers.length) throw unavailable();
  return { prices, offers, dailyReward: dailyRewardOutput(data.dailyReward) };
}
function commercePlayerOutput(data) {
  const state = commerceStateOutput(data);
  const { date, claimed, nextAt } = data.dailyReward;
  if (typeof date !== 'string' || !CALENDAR_DATE.test(date) || typeof claimed !== 'boolean'
    || !validTimestamp(nextAt) || !ISO_TIMESTAMP.test(nextAt)) throw unavailable();
  return {
    ...playerStoreOutput(data),
    prices: state.prices,
    offers: state.offers,
    hiddenItemIds: ownedCosmetics(data.hiddenItemIds),
    dailyReward: { ...state.dailyReward, date, claimed, nextAt },
  };
}
function playerStoreOutput(data) {
  if (!integerInRange(data.coins, 0, MAX_PLAYER_COINS) || !integerInRange(data.level, 1, 2147483647)
    || !Array.isArray(data.wishlist) || data.wishlist.length > MAX_WISHLIST
    || !data.wishlist.every(validCosmeticId) || new Set(data.wishlist).size !== data.wishlist.length) throw unavailable();
  return { coins: data.coins, level: data.level, wishlist: data.wishlist };
}
function rewardOutput(row) {
  const allItems = row?.allItems === undefined ? false : row.allItems;
  if (!integerInRange(row?.coins, 0, MAX_REWARD_COINS) || !(row.itemId === null || validCosmeticId(row.itemId))
    || typeof allItems !== 'boolean' || (allItems && row.itemId !== null)
    || (row.coins === 0 && row.itemId === null && !allItems)) throw unavailable();
  const result = { coins: row.coins, itemId: row.itemId };
  if (!allItems) return result;
  if (row.itemsGranted !== undefined && !integerInRange(row.itemsGranted, 0, 2048)) throw unavailable();
  return row.itemsGranted === undefined ? { ...result, allItems } : { ...result, allItems, itemsGranted: row.itemsGranted };
}
function rewardCodeOutput(row) {
  if (typeof row?.id !== 'string' || !UUID.test(row.id) || typeof row.code !== 'string' || !REWARD_CODE.test(row.code)
    || typeof row.active !== 'boolean' || !(row.expiresAt === null || validTimestamp(row.expiresAt))
    || !(row.maxUses === null || integerInRange(row.maxUses, 1, 1000000))
    || !integerInRange(row.uses, 0, row.maxUses ?? 2147483647) || !validTimestamp(row.createdAt)) throw unavailable();
  return { id: row.id, code: row.code, ...rewardOutput(row), active: row.active,
    expiresAt: row.expiresAt, maxUses: row.maxUses, uses: row.uses, createdAt: row.createdAt };
}
function bearerToken(request) { return /^Bearer ([^\s]{1,16384})$/i.exec(request.headers.get('authorization') || '')?.[1]; }
function base64url(bytes) { return btoa(String.fromCharCode(...bytes)).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, ''); }
function unbase64url(value) {
  if (!/^[A-Za-z0-9_-]+$/.test(value)) throw unavailable();
  try { return Uint8Array.from(atob(value.replaceAll('-', '+').replaceAll('_', '/')), character => character.charCodeAt(0)); }
  catch { throw unavailable(); }
}
async function sha256(value, cryptography) {
  const bytes = new Uint8Array(await cryptography.subtle.digest('SHA-256', new TextEncoder().encode(value)));
  return Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('');
}

export async function passwordHash(password, cryptography = globalThis.crypto) {
  const salt = cryptography.getRandomValues(new Uint8Array(16));
  const key = await cryptography.subtle.importKey('raw', new TextEncoder().encode(password), 'PBKDF2', false, ['deriveBits']);
  const hash = new Uint8Array(await cryptography.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', iterations: 210000, salt }, key, 256));
  return `pbkdf2-sha256$210000$${base64url(salt)}$${base64url(hash)}`;
}
export async function passwordMatches(password, stored, cryptography = globalThis.crypto) {
  if (typeof stored !== 'string' || stored.length > 256) throw unavailable();
  const parts = stored.split('$');
  if (parts.length !== 4 || parts[0] !== 'pbkdf2-sha256' || parts[1] !== '210000') throw unavailable();
  const salt = unbase64url(parts[2]), expected = unbase64url(parts[3]);
  if (salt.length !== 16 || expected.length !== 32) throw unavailable();
  const key = await cryptography.subtle.importKey('raw', new TextEncoder().encode(password), 'PBKDF2', false, ['deriveBits']);
  const actual = new Uint8Array(await cryptography.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', iterations: 210000, salt }, key, 256));
  let different = 0;
  for (let index = 0; index < expected.length; index++) different |= expected[index] ^ actual[index];
  return different === 0;
}

function allowedOrigin(origin) {
  if (!origin || origin === 'https://jmxxp.github.io') return true;
  try {
    const parsed = new URL(origin);
    return ['http:', 'https:'].includes(parsed.protocol) && ['localhost', '127.0.0.1'].includes(parsed.hostname) && parsed.origin === origin;
  } catch { return false; }
}
function responseHeaders(origin) {
  const headers = new Headers({ 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store', Pragma: 'no-cache', 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer', 'Content-Security-Policy': "default-src 'none'; base-uri 'none'; frame-ancestors 'none'", 'X-Frame-Options': 'DENY', Vary: 'Origin' });
  if (origin && allowedOrigin(origin)) headers.set('Access-Control-Allow-Origin', origin);
  headers.set('Access-Control-Allow-Headers', 'authorization, apikey, content-type, x-client-info');
  headers.set('Access-Control-Allow-Methods', 'POST, OPTIONS');
  return headers;
}
export function createUnavailableHandler() {
  return request => {
    const origin = request.headers.get('origin') || '';
    const headers = responseHeaders(origin);
    if (!allowedOrigin(origin)) return new Response(JSON.stringify({ error: { code: 'forbidden', message: 'Origem não permitida.' } }), { status: 403, headers });
    if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers });
    if (request.method !== 'POST') {
      headers.set('Allow', 'POST, OPTIONS');
      return new Response(JSON.stringify({ error: { code: 'invalid_method', message: 'Método não permitido.' } }), { status: 405, headers });
    }
    return new Response(JSON.stringify({ error: { code: 'offline', message: 'Serviço temporariamente indisponível.' } }), { status: 503, headers });
  };
}
async function readBody(request, timeoutMs = BODY_TIMEOUT_MS) {
  if (!request.headers.get('content-type')?.toLowerCase().startsWith('application/json')) throw fault('invalid_input', 'Envie uma solicitação JSON.', 415);
  if (Number(request.headers.get('content-length')) > MAX_BODY) throw fault('invalid_input', 'Solicitação muito grande.', 413);
  const reader = request.body?.getReader();
  if (!reader) throw invalidInput();
  const chunks = []; let length = 0;
  const deadline = request.signal.constructor.timeout(timeoutMs);
  let stopped, expired;
  const interruption = new Promise((_, reject) => {
    stopped = () => reject(fault('request_timeout', 'Solicitação interrompida. Tente novamente.', 408));
    expired = () => reject(fault('request_timeout', 'O envio demorou demais. Tente novamente.', 408));
    request.signal.addEventListener('abort', stopped, { once: true });
    deadline.addEventListener('abort', expired, { once: true });
    if (request.signal.aborted) stopped();
  });
  try {
    while (true) {
      const item = await Promise.race([reader.read(), interruption]);
      if (item.done) break;
      length += item.value.byteLength;
      if (length > MAX_BODY) throw fault('invalid_input', 'Solicitação muito grande.', 413);
      chunks.push(item.value);
    }
  } finally {
    request.signal.removeEventListener('abort', stopped);
    deadline.removeEventListener('abort', expired);
    void reader.cancel().catch(() => {});
    reader.releaseLock();
  }
  const bytes = new Uint8Array(length); let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
  let data;
  try { data = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes)); } catch { throw invalidInput(); }
  if (!data || typeof data !== 'object' || Array.isArray(data)) throw invalidInput();
  return data;
}

function versionValue(value) {
  if (typeof value !== 'string' || value.length > 64 || !VERSION.test(value.trim())) throw invalidInput();
  return value.trim();
}
export function createBoundedFetch(fetchImplementation = globalThis.fetch, timeoutMs = BACKEND_TIMEOUT_MS) {
  return (input, init = {}) => {
    const deadline = AbortSignal.timeout(timeoutMs);
    const inherited = init['signal'] || (input instanceof Request ? input.signal : null);
    return fetchImplementation(input, { ...init, signal: inherited ? AbortSignal.any([inherited, deadline]) : deadline });
  };
}
function epicJson(segment) {
  const value = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(unbase64url(segment)));
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw invalidPlayerSession();
  return value;
}

function createEpicKeyLookup(jwksUrl, cryptography, fetchJwks) {
  let keys = new Map();
  let freshUntil = 0;
  let nextRefresh = 0;
  let refreshFailed = false;
  let refreshing;

  async function refresh(at) {
    const signal = AbortSignal.timeout(EPIC_JWKS_TIMEOUT_MS);
    const response = await fetchJwks(jwksUrl, { signal, redirect: 'error', headers: { Accept: 'application/json' } });
    if (!response.ok) throw unavailable();
    const document = await readBody({ headers: response.headers, body: response.body, signal }, EPIC_JWKS_TIMEOUT_MS);
    if (!Array.isArray(document.keys) || document.keys.length < 1 || document.keys.length > 16) throw unavailable();
    const next = new Map();
    for (const jwk of document.keys) {
      if (jwk?.kty !== 'RSA' || jwk.alg !== 'RS256' || typeof jwk.kid !== 'string' || !EPIC_KEY_ID.test(jwk.kid)
        || (jwk.use !== undefined && jwk.use !== 'sig')) continue;
      if (typeof jwk.n !== 'string' || !/^[A-Za-z0-9_-]{342,684}$/.test(jwk.n)
        || typeof jwk.e !== 'string' || !/^[A-Za-z0-9_-]{1,16}$/.test(jwk.e) || next.has(jwk.kid)) throw unavailable();
      const key = await cryptography.subtle.importKey('jwk', {
        kty: 'RSA', n: jwk.n, e: jwk.e, alg: 'RS256',
      }, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']);
      next.set(jwk.kid, key);
    }
    if (!next.size) throw unavailable();
    keys = next;
    freshUntil = at + EPIC_JWKS_TTL_MS;
  }

  return async (kid, at) => {
    if (at < freshUntil && keys.has(kid)) return keys.get(kid);
    if (!refreshing && at >= nextRefresh) {
      nextRefresh = at + EPIC_JWKS_REFRESH_MS;
      refreshing = refresh(at).then(() => { refreshFailed = false; })
        .catch(() => { refreshFailed = true; throw unavailable(); })
        .finally(() => { refreshing = undefined; });
    }
    if (refreshing) await refreshing;
    if (refreshFailed || at >= freshUntil) throw unavailable();
    return keys.get(kid);
  };
}

function createEpicVerifier(clientIds, cryptography, fetchJwks, now) {
  const audiences = new Set((typeof clientIds === 'string' ? clientIds.split(',') : [])
    .map(id => id.trim()).filter(id => /^[A-Za-z0-9_-]{1,256}$/.test(id)));
  // Each trusted issuer pins its own URL, key cache and refresh cooldown.
  const issuerKeys = new Map(EPIC_ISSUERS.map(issuer => [
    issuer, createEpicKeyLookup(`${issuer}/.well-known/jwks.json`, cryptography, fetchJwks),
  ]));
  return async token => {
    if (!token || !/^[A-Za-z0-9_-]{1,1024}\.[A-Za-z0-9_-]{1,8192}\.[A-Za-z0-9_-]{1,1024}$/.test(token)) throw invalidPlayerSession();
    if (!audiences.size) throw unavailable();
    const [protectedHeader, payload, signature] = token.split('.');
    let header, claims, signatureBytes;
    try {
      header = epicJson(protectedHeader);
      claims = epicJson(payload);
      signatureBytes = unbase64url(signature);
    } catch { throw invalidPlayerSession(); }
    const at = Date.parse(now());
    const nowSeconds = Math.floor(at / 1000);
    if (!Number.isFinite(at)) throw unavailable();
    const getKey = issuerKeys.get(claims.iss);
    if (header.alg !== 'RS256' || header.t !== 'id_token' || typeof header.kid !== 'string' || !EPIC_KEY_ID.test(header.kid)
      || header.crit !== undefined || (header.b64 !== undefined && header.b64 !== true)
      || !getKey || !audiences.has(claims.aud) || typeof claims.sub !== 'string' || !EPIC_ACCOUNT_ID.test(claims.sub)
      || !Number.isSafeInteger(claims.iat) || claims.iat < 1 || claims.iat > nowSeconds + EPIC_CLOCK_SKEW_SECONDS
      || !Number.isSafeInteger(claims.exp) || claims.exp <= nowSeconds || claims.exp <= claims.iat
      || (claims.nbf !== undefined && (!Number.isSafeInteger(claims.nbf) || claims.nbf > nowSeconds + EPIC_CLOCK_SKEW_SECONDS
        || claims.nbf >= claims.exp))) throw invalidPlayerSession();
    const key = await getKey(header.kid, at);
    if (!key || !await cryptography.subtle.verify('RSASSA-PKCS1-v1_5', key, signatureBytes, new TextEncoder().encode(`${protectedHeader}.${payload}`))) throw invalidPlayerSession();
    // The account RPC normalizes and bounds names. Remove byte sequences
    // that PostgreSQL JSON cannot accept before passing the signed claim.
    const displayName = typeof claims.dn === 'string'
      ? claims.dn.slice(0, 320).replace(/[\x00\uD800-\uDFFF]/gu, '') || null : null;
    return { epicAccountId: claims.sub, displayName };
  };
}

function fileManifest(value, requirePath = true, uploadLimitBytes = DEFAULT_UPLOAD_LIMIT) {
  if (!value || typeof value !== 'object' || Array.isArray(value) || !PLATFORMS.includes(value.platform)) throw invalidInput();
  const { platform, fileName, size, path } = value;
  if (typeof fileName !== 'string' || fileName.length < 1 || fileName.length > 180 || /[\\/\x00-\x1f\x7f]/.test(fileName) || fileName.trim() !== fileName) throw invalidInput();
  if (!EXTENSIONS[platform].includes(fileName.split('.').pop().toLowerCase()) || !Number.isSafeInteger(size) || size < 1 || size > uploadLimitBytes) throw invalidInput();
  if (requirePath && (typeof path !== 'string' || path.length < 1 || path.length > 512 || /[\\\x00-\x1f\x7f]/.test(path) || path.startsWith('/') || path.split('/').some(part => !part || part === '.' || part === '..'))) throw invalidInput();
  return requirePath ? { platform, path, fileName, size } : { platform, fileName, size };
}
function settingsOutput(settings, objectUploadLimitBytes = DEFAULT_UPLOAD_LIMIT) { return { visibility: settings.visibility, universalEnabled: settings.download_universal_enabled, version: settings.version, releaseNotes: settings.release_notes, hasPassword: Boolean(settings.download_password_hash), uploadLimitBytes: UPLOAD_LIMIT, objectUploadLimitBytes, multipartPartSizeBytes: PART_LIMIT, updatedAt: settings.updated_at }; }
function installerOutput(item) { return { platform: item.platform, path: item.path, fileName: item.file_name, size: Number(item.size), version: item.version, updatedAt: item.updated_at, currentHistoryId: item.current_history_id, ...(item.multipart_upload_id ? { kind: 'multipart', uploadId: item.multipart_upload_id, sha256: item.sha256 } : {}) }; }
function publishedInstaller(item) {
  try {
    const multipart = Boolean(item.multipart_upload_id);
    const file = fileManifest(installerOutput(item), !multipart, UPLOAD_LIMIT);
    const version = versionValue(item.version);
    if (multipart) {
      if (!UUID.test(item.multipart_upload_id) || !SHA256.test(item.sha256)) throw unavailable();
    } else {
      if (!file.path.startsWith(`${file.platform}/`)) throw unavailable();
      versionValue(file.path.split('/')[1]);
    }
    return { ...item, ...file, file_name: file.fileName, version };
  } catch { throw unavailable(); }
}
function feedbackOutput(item) { return { id: item.id, name: item.name, contact: item.contact || '', message: item.message, kind: item.kind || 'feedback', source: item.source || 'site', status: item.status, note: item.note, receivedAt: item.created_at, updatedAt: item.updated_at }; }
function announcementOutput(item) { return { id: item.id, title: item.title, message: item.message, active: item.active, publishedAt: item.published_at, updatedAt: item.updated_at }; }

function playerOutput(account) {
  if (typeof account?.id !== 'string' || !UUID.test(account.id) || typeof account.displayName !== 'string' || !account.displayName.trim()
    || typeof account.createdAt !== 'string' || !Number.isFinite(Date.parse(account.createdAt))) throw unavailable();
  return { id: account.id, displayName: account.displayName, createdAt: account.createdAt };
}

function adminPlayerOutput(account) {
  const player = playerOutput(account);
  const { bannedAt, banReason } = account;
  if (bannedAt !== null && (typeof bannedAt !== 'string' || !Number.isFinite(Date.parse(bannedAt)))) throw unavailable();
  if (banReason !== null && typeof banReason !== 'string') throw unavailable();
  return { ...player, bannedAt, banReason };
}

function validRevision(value) { return Number.isSafeInteger(value) && value >= 0; }
function validCosmeticId(value) { return typeof value === 'string' && COSMETIC_ID.test(value); }
function boundedText(value, length) {
  return typeof value === 'string' && !/[\x00-\x1f\x7f]/.test(value) && Array.from(value.trim()).length <= length;
}
function unexpectedFields(body, fields) { return Object.keys(body).some(key => key !== 'action' && !fields.includes(key)); }
function cosmeticOutput(value) {
  if (!validCosmeticId(value?.id) || !validCosmeticId(value.nativeId) || !COSMETIC_SLOTS.includes(value.slot)
    || !COSMETIC_RARITIES.includes(value.rarity) || !COSMETIC_SOURCES.includes(value.source)
    || !boundedText(value.name, 96) || !value.name.trim() || typeof value.active !== 'boolean') throw unavailable();
  return { id: value.id, slot: value.slot, nativeId: value.nativeId, name: value.name, rarity: value.rarity, source: value.source, active: value.active };
}
function cosmeticList(value, max = MAX_COSMETICS) {
  if (!Array.isArray(value) || value.length > max) throw unavailable();
  const items = value.map(cosmeticOutput);
  if (new Set(items.map(item => item.id)).size !== items.length) throw unavailable();
  return items;
}
function ownedCosmetics(value) {
  if (!Array.isArray(value) || value.length > MAX_COSMETICS || !value.every(validCosmeticId)
    || new Set(value).size !== value.length) throw unavailable();
  return value;
}

export function createHandler(dependencies) {
  const { service, createAuthClient, rateSecret } = dependencies;
  const accessCodeSecret = dependencies.accessCodeSecret || rateSecret;
  let accessCodeKey;
  const cryptography = dependencies.crypto || globalThis.crypto;
  const now = dependencies.now || (() => new Date().toISOString());
  const uuid = dependencies.randomUUID || (() => cryptography.randomUUID());
  const verifyEpic = createEpicVerifier(dependencies.epicClientIds, cryptography, dependencies.fetchEpicJwks || globalThis.fetch, now);
  function signedStorageURL(value, upload = false, bucket = BUCKET) {
    try {
      const url = new URL(value);
      const prefix = `/storage/v1/object/${upload ? 'upload/sign' : 'sign'}/${bucket}/`;
      if (url.protocol !== 'https:' || url.username || url.password || url.hash || !url.pathname.startsWith(prefix)
        || (dependencies.storageOrigin && url.origin !== dependencies.storageOrigin)) throw unavailable();
      return url.href;
    } catch { throw unavailable(); }
  }
  const publicCacheTtlMs = Number.isSafeInteger(dependencies.publicCacheTtlMs) ? Math.max(0, Math.min(5000, dependencies.publicCacheTtlMs)) : 0;
  const bodyTimeoutMs = Number.isSafeInteger(dependencies.bodyTimeoutMs) ? Math.max(1, Math.min(BODY_TIMEOUT_MS, dependencies.bodyTimeoutMs)) : BODY_TIMEOUT_MS;
  const publicCache = new Map();
  let cacheEpoch = 0, activeRequests = 0, rateKey;
  function invalidatePublic() { cacheEpoch++; publicCache.clear(); }
  async function cachedPublic(name, load) {
    if (!publicCacheTtlMs) return load();
    const cached = publicCache.get(name);
    if (cached && cached.until > Date.now()) return cached.value;
    const epoch = cacheEpoch;
    const value = await load();
    if (cacheEpoch === epoch) publicCache.set(name, { until: Date.now() + publicCacheTtlMs, value });
    return value;
  }
  // Larger files remain opt-in until the project's Storage plan and limits support them.
  const requestedUploadLimit = dependencies.uploadLimitBytes;
  const uploadLimitBytes = Number.isSafeInteger(requestedUploadLimit) && requestedUploadLimit > 0 && requestedUploadLimit <= DEFAULT_UPLOAD_LIMIT ? requestedUploadLimit : DEFAULT_UPLOAD_LIMIT;
  const storageBudgetBytes = Number.isSafeInteger(dependencies.storageBudgetBytes) && dependencies.storageBudgetBytes > 0 ? dependencies.storageBudgetBytes : DEFAULT_STORAGE_BUDGET;

  async function multipartRpc(name, args, nullable = false) {
    const result = await service.rpc(name, args);
    if (result?.error) {
      if (result.error.message === 'invox_storage_quota_exceeded') throw fault('storage_quota_exceeded', 'Não há espaço disponível para este envio. Libere envios pendentes antes de tentar novamente.', 409);
      if (result.error.message === 'invox_installer_changed') throw fault('installer_changed', 'O instalador publicado mudou. Atualize o painel antes de confirmar a substituição.', 409);
      if (result.error.message === 'invox_replacement_conflict') throw fault('replacement_conflict', 'Esta confirmação pertence a outro arquivo. Atualize o painel para continuar.', 409);
      if (result.error.message === 'invox_download_ticket_expired') throw fault('download_expired', 'Este download expirou ou o acesso foi alterado. Inicie o download novamente.', 401);
      if (result.error.code === '42501') throw fault('forbidden', 'Este envio não está disponível para sua conta.', 403);
      if (result.error.code === 'P0002') throw fault('unavailable', 'Este instalador não está disponível.', 404);
      if (result.error.code === '22023') throw invalidInput();
      throw unavailable();
    }
    if (!result || (!nullable && result.data == null)) throw unavailable();
    return result.data;
  }
  async function accessRpc(name, args) {
    const result = await service.rpc(name, args);
    if (result?.error) {
      const messages = {
        invox_invalid_code: ['invalid_code', 'Código de acesso inválido.', 403],
        invox_code_exhausted: ['code_exhausted', 'Este código já atingiu o limite de downloads.', 403],
        invox_code_revoked: ['code_revoked', 'Este código foi desativado.', 403],
        invox_code_expired: ['code_expired', 'Este código expirou.', 403],
        invox_code_attempt_conflict: ['code_attempt_conflict', 'Esta tentativa pertence a outro download. Inicie uma nova tentativa.', 409],
        invox_code_creation_conflict: ['code_creation_conflict', 'Este pedido já foi usado com outros parâmetros. Gere um novo código.', 409],
        invox_code_collision: ['code_collision', 'Não foi possível gerar este token. Tente novamente.', 409],
        invox_download_changed: ['download_changed', 'O instalador foi atualizado. Tente novamente.', 409],
        invox_download_mode_changed: ['download_changed', 'O acesso ao site foi atualizado. Tente novamente.', 409],
        invox_download_ticket_expired: ['download_expired', 'Este download expirou. Inicie uma nova tentativa.', 401],
        invox_universal_changed: ['password_required', 'A chave universal foi alterada. Informe-a novamente.', 401]
      };
      if (messages[result.error.message]) throw fault(...messages[result.error.message]);
      if (result.error.code === '22023') throw invalidInput();
      if (result.error.code === 'P0002') throw fault('unavailable', 'Este instalador ou código não está disponível.', 404);
      if (result.error.code === '42501') throw fault('forbidden', 'Sua conta não tem acesso a esta operação.', 403);
      throw unavailable();
    }
    if (!result || result.data == null) throw unavailable();
    return result.data;
  }
  async function deriveAccessSecret(context) {
    if (typeof accessCodeSecret !== 'string' || !accessCodeSecret) throw unavailable();
    accessCodeKey ||= cryptography.subtle.importKey('raw', new TextEncoder().encode(accessCodeSecret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
    return Array.from(new Uint8Array(await cryptography.subtle.sign('HMAC', await accessCodeKey, new TextEncoder().encode(context))), value => value.toString(16).padStart(2, '0')).join('');
  }
  async function shortCode(id, nonce) {
    const hex = await deriveAccessSecret('invox-short-code:v1:' + id + ':' + nonce);
    let value = Number.parseInt(hex.slice(0, 8), 16) >>> 2, code = '';
    for (let index = 0; index < 6; index++) { code = SHORT_CODE_ALPHABET[value & 31] + code; value = Math.floor(value / 32); }
    return code;
  }
  async function recoverCode(metadata, shortOnly = false) {
    if (!metadata?.entry || !UUID.test(metadata.entry.id) || ![0, 1].includes(metadata.formatVersion)
      || !Number.isInteger(metadata.nonce) || metadata.nonce < 0 || metadata.nonce > 1024 || !SHA256.test(metadata.hash)
      || (shortOnly && metadata.formatVersion !== 1)) throw unavailable();
    const code = metadata.formatVersion === 1 ? await shortCode(metadata.entry.id, metadata.nonce)
      : 'INVOX-' + (await deriveAccessSecret('invox-code:v1:' + metadata.entry.id)).toUpperCase();
    if (await sha256(code, cryptography) !== metadata.hash) throw unavailable();
    return { ...metadata.entry, code };
  }
  async function codePoolOutput(pool) {
    if (!pool || !['valid', 'used', 'inactive', 'legacy'].every(key => Array.isArray(pool[key]) && pool[key].length <= 100)
      || !pool.totals || !['valid', 'used', 'inactive', 'legacy'].every(key => Number.isSafeInteger(pool.totals[key]) && pool.totals[key] >= 0)
      || !Number.isFinite(Date.parse(pool.evaluatedAt))) throw unavailable();
    const [valid, used, inactive] = await Promise.all(['valid', 'used', 'inactive'].map(key => Promise.all(pool[key].map(item => recoverCode(item, true)))));
    return { valid, used, inactive, legacy: pool.legacy, totals: pool.totals, evaluatedAt: pool.evaluatedAt };
  }
  async function downloadCodePool(admin) {
    return codePoolOutput(await accessRpc('invox_admin_code_pool', { p_admin_id: admin.user_id }));
  }
  async function selectCopyDownloadCodes(body, admin) {
    const count = body.count, excludeIds = body.excludeIds === undefined ? [] : body.excludeIds;
    if (!Number.isInteger(count) || count < 1 || count > 100 || !Array.isArray(excludeIds) || excludeIds.length > 500
      || excludeIds.some(value => typeof value !== 'string' || !UUID.test(value))) throw invalidInput();
    const result = await accessRpc('invox_select_copy_download_codes', { p_admin_id: admin.user_id, p_count: count, p_exclude_ids: excludeIds.map(value => value.toLowerCase()) });
    if (!Array.isArray(result.metadata) || result.metadata.length > count || !Number.isFinite(Date.parse(result.evaluatedAt))
      || !Number.isSafeInteger(result.availableCount) || result.availableCount < result.metadata.length
      || !Number.isSafeInteger(result.totalEligible) || result.totalEligible < result.availableCount
      || result.metadata.some(item => item.entry?.usedCount !== 0 || item.entry?.status !== 'active')) throw unavailable();
    const recovered = await Promise.all(result.metadata.map(item => recoverCode(item, true)));
    return { codes: recovered.map(item => item.code), entries: recovered.map(({ code, ...entry }) => entry), evaluatedAt: result.evaluatedAt, availableCount: result.availableCount, totalEligible: result.totalEligible };
  }
  async function createDownloadCode(body, admin) {
    const id = uploadId(body.id).toLowerCase(), label = body.label === undefined ? '' : body.label, maxUses = body.maxUses === undefined ? 1 : body.maxUses;
    const hours = body.validForHours == null ? null : body.validForHours;
    if (typeof label !== 'string' || label.trim().length > 80 || /[\x00-\x1f\x7f]/.test(label)
      || !Number.isInteger(maxUses) || maxUses < 1 || maxUses > 1000 || (hours !== null && (!Number.isInteger(hours) || hours < 1 || hours > 8760))) throw invalidInput();
    const params = { p_admin_id: admin.user_id, p_id: id, p_label: label.trim(), p_max_uses: maxUses, p_valid_for_hours: hours };
    const previous = await accessRpc('invox_lookup_code_creation', params);
    if (previous.found === true) {
      const recovered = await recoverCode(previous.metadata);
      const downloadCodes = await accessRpc('invox_download_codes_list', { p_admin_id: admin.user_id, p_limit: 100 });
      if (!Array.isArray(downloadCodes)) throw unavailable();
      const { code, ...entry } = recovered; return { code, entry, downloadCodes };
    }
    if (previous.found !== false) throw unavailable();
    for (let nonce = 0; nonce < 32; nonce++) {
      const code = await shortCode(id, nonce);
      try {
        const result = await accessRpc('invox_create_short_code', { ...params, p_code_hash: await sha256(code, cryptography), p_nonce: nonce });
        const recovered = await recoverCode(result.metadata);
        if (!Array.isArray(result.downloadCodes)) throw unavailable();
        const { code: actualCode, ...entry } = recovered; return { code: actualCode, entry, downloadCodes: result.downloadCodes };
      } catch (error) { if (!SAFE_FAULTS.has(error) || error.code !== 'code_collision') throw error; }
    }
    throw unavailable();
  }
  async function createDownloadCodes(body, admin) {
    const id = uploadId(body.id).toLowerCase(), label = body.label === undefined ? '' : body.label, count = body.count;
    const maxUses = body.maxUses === undefined ? 1 : body.maxUses, hours = body.validForHours == null ? null : body.validForHours;
    if (typeof label !== 'string' || label.trim().length > 80 || /[\x00-\x1f\x7f]/.test(label)
      || !Number.isInteger(count) || count < 1 || count > 100 || !Number.isInteger(maxUses) || maxUses < 1 || maxUses > 1000
      || (hours !== null && (!Number.isInteger(hours) || hours < 1 || hours > 8760))) throw invalidInput();
    const params = { p_admin_id: admin.user_id, p_id: id, p_label: label.trim(), p_count: count, p_max_uses: maxUses, p_valid_for_hours: hours };
    const output = async (metadata, downloadCodes) => {
      if (!Array.isArray(metadata) || metadata.length !== count || !Array.isArray(downloadCodes)) throw unavailable();
      const recovered = await Promise.all(metadata.map(item => recoverCode(item)));
      if (new Set(recovered.map(item => item.id)).size !== count) throw unavailable();
      return { codes: recovered.map(item => item.code), entries: recovered.map(({ code, ...entry }) => entry), downloadCodes };
    };
    const previous = await accessRpc('invox_lookup_code_batch', params);
    if (previous.found === true) return output(previous.metadata, await accessRpc('invox_download_codes_list', { p_admin_id: admin.user_id, p_limit: 100 }));
    if (previous.found !== false) throw unavailable();
    const ids = await Promise.all(Array.from({ length: count }, async (_, index) => {
      const hex = await deriveAccessSecret('invox-code-batch-entry:v1:' + id + ':' + index);
      return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-4${hex.slice(13, 16)}-8${hex.slice(17, 20)}-${hex.slice(20, 32)}`;
    }));
    for (let nonce = 0; nonce < 32; nonce++) {
      const manifest = await Promise.all(ids.map(async entryId => ({ id: entryId, hash: await sha256(await shortCode(entryId, nonce), cryptography), nonce })));
      if (new Set(manifest.map(item => item.hash)).size !== count) continue;
      try {
        const result = await accessRpc('invox_create_short_codes', { ...params, p_codes: manifest });
        return output(result.metadata, result.downloadCodes);
      } catch (error) { if (!SAFE_FAULTS.has(error) || error.code !== 'code_collision') throw error; }
    }
    throw unavailable();
  }
  function opaqueToken() { return Array.from(cryptography.getRandomValues(new Uint8Array(32)), byte => byte.toString(16).padStart(2, '0')).join(''); }
  function uploadId(value) { if (typeof value !== 'string' || !UUID.test(value)) throw invalidInput(); return value; }
  function partIndex(value) { if (!Number.isInteger(value) || value < 0 || value > 76) throw invalidInput(); return value; }
  async function opportunisticCleanup(admin) {
    // Maintenance is bounded and optional. Quota checks still fail closed if it fails.
    try {
      const rows = await multipartRpc('invox_multipart_cleanup_due', { p_admin_id: admin.user_id, p_limit: 2 });
      if (!Array.isArray(rows) || rows.length > 2) throw unavailable();
      for (const row of rows) {
        const id = uploadId(row.uploadId);
        if (!Array.isArray(row.paths) || row.paths.length > 77 || row.paths.some(path => typeof path !== 'string' || !path.startsWith(`uploads/${id}/`) || !/^uploads\/[a-f0-9-]{36}\/[0-9]{3}-[a-f0-9]{64}\.part$/.test(path))) throw unavailable();
        if (row.paths.length) { const removed = await service.storage.from(PART_BUCKET).remove(row.paths); if (removed.error) throw unavailable(); }
        await multipartRpc('invox_purge_multipart_due', { p_admin_id: admin.user_id, p_upload_id: id }, true);
      }
    } catch { /* Failed maintenance keeps its quota reservation and can be retried. */ }
  }

  async function rateLimit(request, category, seconds, limit, identity = '') {
    const ip = (request.headers.get('x-forwarded-for') || '').split(',').at(-1).trim().slice(0, 128) || 'unknown';
    rateKey ||= cryptography.subtle.importKey('raw', new TextEncoder().encode(rateSecret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
    const bytes = new Uint8Array(await cryptography.subtle.sign('HMAC', await rateKey, new TextEncoder().encode(identity || ip)));
    const keyHash = Array.from(bytes, value => value.toString(16).padStart(2, '0')).join('');
    const result = await service.rpc('invox_take_rate_limit', { p_key_hash: keyHash, p_category: category, p_window_seconds: seconds, p_limit: limit });
    if (result.error || typeof result.data !== 'boolean') throw unavailable();
    if (!result.data) throw Object.assign(fault('rate_limited', 'Muitas tentativas. Aguarde alguns minutos e tente novamente.', 429), { retryAfter: seconds });
  }
  async function getSettings() {
    const settings = resultData(await service.from('invox_site_settings').select(SETTINGS_COLUMNS).eq('id', true).single());
    if (!['public', 'private'].includes(settings.visibility) || typeof settings.version !== 'string' || settings.version.length > 64 || !VERSION.test(settings.version)) throw unavailable();
    return settings;
  }
  async function installers() { return resultData(await service.from('invox_installers').select(INSTALLER_COLUMNS)); }
  async function announcements(activeOnly = false) {
    let query = service.from('invox_announcements').select(ANNOUNCEMENT_COLUMNS);
    if (activeOnly) query = query.eq('active', true);
    return resultData(await query.order('published_at', { ascending: false }).order('id', { ascending: false }).limit(activeOnly ? 20 : 100));
  }
  async function recordAnalytics(kind, eventId = null, platform = null) {
    const result = await service.rpc('invox_record_analytics', { p_kind: kind, p_event_id: eventId, p_platform: platform });
    if (result.error || typeof result.data !== 'boolean') throw unavailable();
    return result.data;
  }
  async function trackView(request, body) {
    if (typeof body.eventId !== 'string' || !UUID.test(body.eventId)) throw invalidInput();
    await rateLimit(request, 'page_view', 60, 60);
    return { recorded: await recordAnalytics('page_view', body.eventId) };
  }
  async function analytics(body) {
    const period = body.period === undefined ? 'week' : body.period;
    if (!['day', 'week', 'month', 'year'].includes(period)) throw invalidInput();
    return resultData(await service.rpc('invox_analytics_report', { p_period: period }));
  }
  async function resetAnalytics(admin) {
    const data = resultData(await service.rpc('invox_reset_analytics', { p_admin_id: admin.user_id }));
    if (typeof data.startedAt !== 'string' || !Number.isFinite(Date.parse(data.startedAt)) || !Number.isSafeInteger(data.generation) || data.generation < 1) throw unavailable();
    return { startedAt: data.startedAt, generation: data.generation };
  }
  async function lookupAdmin(user) {
    if (!user?.id || typeof user.email !== 'string' || !user.email_confirmed_at) throw fault('unauthorized', 'Entre com uma conta administrativa autorizada.', 401);
    const result = await service.from('invox_admins').select(ADMIN_COLUMNS).eq('user_id', user.id).eq('enabled', true).maybeSingle();
    if (result.error) throw unavailable();
    const admin = result.data;
    if (!admin || !admin.enabled || admin.user_id !== user.id || admin.email !== user.email.trim().toLowerCase()) throw fault('forbidden', 'Sua conta não tem acesso a este painel.', 403);
    return admin;
  }
  async function authenticate(request) {
    const token = bearerToken(request);
    if (!token) throw fault('unauthorized', 'Entre no painel para continuar.', 401);
    await rateLimit(request, 'admin_auth', 60, 120);
    const result = await service.auth.getUser(token);
    if (result.error || !result.data?.user) throw fault('unauthorized', 'Sua sessão expirou. Entre novamente.', 401);
    return lookupAdmin(result.data.user);
  }
  async function authenticatePlayer(request, scope) {
    const identity = await verifyEpic(bearerToken(request));
    await rateLimit(request, scope, 60, 120);
    return identity;
  }
  function requireActivePlayer(result) {
    if (result.status === 'banned') throw fault('account_banned', 'Esta conta está banida do INVOX.', 403);
    if (result.status !== 'active') throw unavailable();
  }
  async function playerBootstrap(request, body) {
    if (Object.keys(body).length !== 1) throw invalidInput();
    const { epicAccountId, displayName } = await authenticatePlayer(request, 'player_bootstrap');
    const profile = resultData(await service.rpc('invox_epic_player_bootstrap', {
      p_epic_account_id: epicAccountId, p_display_name: displayName,
    }));
    requireActivePlayer(profile);
    return { account: playerOutput(profile.account), dailyRewards: true, birthdayRewards: true };
  }
  async function playerBirthday(request, body) {
    const save = body.action === 'player-birthday-set';
    if (unexpectedFields(body, save ? ['day', 'month'] : []) || (save && !validBirthdayDate(body.day, body.month))) throw invalidInput();
    const { epicAccountId } = await authenticatePlayer(request, 'player_birthday');
    if (save) await rateLimit(request, 'player_birthday_set', 60, 8, epicAccountId);
    const lookup = await service.rpc('invox_epic_player_id', { p_epic_account_id: epicAccountId });
    if (lookup.error) throw unavailable();
    if (lookup.data === null) throw fault('account_not_initialized', 'Sincronize sua conta INVOX antes de registrar o aniversário.', 409);
    if (typeof lookup.data !== 'string' || !UUID.test(lookup.data)) throw unavailable();
    const result = await service.rpc(save ? 'invox_player_birthday_set' : 'invox_player_birthday_state', {
      p_player_id: lookup.data, ...(save ? { p_day: body.day, p_month: body.month } : {}),
    });
    if (result.error?.code === '22023') throw invalidInput();
    const data = resultData(result);
    if (data.status === 'birthday_already_set') throw fault(data.status, 'O aniversário desta conta já foi registrado.', 409);
    if (data.status === 'account_not_initialized') throw storeFailure(data.status);
    if (data.status !== 'wallet_full') requireActivePlayer(data);
    const date = birthdayDateOutput(data.birthday);
    const reward = birthdaySettingsOutput({ enabled: data.birthday.enabled, coins: data.birthday.rewardCoins });
    const { newlyClaimed, grantedCoins } = data.birthday;
    if (!integerInRange(data.coins, 0, MAX_PLAYER_COINS) || typeof newlyClaimed !== 'boolean'
      || !integerInRange(grantedCoins, 0, MAX_REWARD_COINS) || (newlyClaimed && (!date.claimed || grantedCoins === 0))) throw unavailable();
    return { birthday: { ...date, ...reward, newlyClaimed, grantedCoins, balance: data.coins, walletFull: data.status === 'wallet_full' } };
  }
  async function playerCosmetics(request, body) {
    const { catalogRevision = null, inventoryRevision = null } = body;
    if (unexpectedFields(body, ['catalogRevision', 'inventoryRevision'])
      || (catalogRevision !== null && !validRevision(catalogRevision))
      || (inventoryRevision !== null && !validRevision(inventoryRevision))) throw invalidInput();
    const { epicAccountId } = await authenticatePlayer(request, 'player_cosmetics');
    const lookup = await service.rpc('invox_epic_player_id', { p_epic_account_id: epicAccountId });
    if (lookup.error) throw unavailable();
    const userId = lookup.data;
    if (userId === null) throw fault('account_not_initialized', 'Sincronize sua conta Epic antes de abrir o inventário.', 409);
    if (typeof userId !== 'string' || !UUID.test(userId)) throw unavailable();
    const data = resultData(await service.rpc('invox_player_cosmetics_snapshot', {
      p_user_id: userId, p_catalog_revision: catalogRevision, p_inventory_revision: inventoryRevision,
    }));
    requireActivePlayer(data);
    if (!validRevision(data.catalogRevision) || !validRevision(data.inventoryRevision)) throw unavailable();
    return {
      catalogRevision: data.catalogRevision,
      inventoryRevision: data.inventoryRevision,
      ...(catalogRevision !== data.catalogRevision ? { items: cosmeticList(data.items) } : {}),
      ...(inventoryRevision !== data.inventoryRevision ? { ownedItemIds: ownedCosmetics(data.ownedItemIds) } : {}),
    };
  }
  function storeFailure(status) {
    switch (status) {
      case 'account_not_initialized': return fault(status, 'Sincronize sua conta Epic antes de abrir a loja.', 409);
      case 'banned': return fault('account_banned', 'Esta conta está banida do INVOX.', 403);
      case 'wishlist_full': return fault(status, 'Sua lista de desejos está cheia.', 409);
      case 'item_unavailable': return fault(status, 'Este item não está disponível.', 409);
      case 'item_already_owned': return fault(status, 'Você já possui o item oferecido por este código.', 409);
      case 'already_owned': return fault(status, 'Você já possui todos os itens desta oferta.', 409);
      case 'insufficient_coins': return fault(status, 'O saldo de moedas é insuficiente.', 409);
      case 'price_changed': return fault(status, 'O preço mudou. Confira o valor atualizado antes de comprar.', 409);
      case 'request_conflict': return fault(status, 'Esta solicitação já foi usada em outra compra.', 409);
      case 'daily_unavailable': return fault(status, 'A recompensa diária está indisponível.', 404);
      case 'offer_limit': return fault(status, 'O limite de ofertas foi atingido.', 409);
      case 'code_unavailable': return fault(status, 'Código indisponível. Confira o código, a validade e o limite de usos.', 404);
      case 'already_redeemed': return fault(status, 'Este código já foi resgatado nesta conta.', 409);
      case 'wallet_full': return fault(status, 'O saldo desta conta atingiu o limite.', 409);
      case 'code_not_found': return fault(status, 'Código não encontrado.', 404);
      case 'code_conflict': return fault(status, 'Já existe um código com este texto.', 409);
      case 'code_immutable': return fault(status, 'O texto de um código publicado não pode ser alterado.', 409);
      case 'limit_below_uses': return fault(status, 'O limite precisa comportar os resgates já efetuados.', 409);
      default: return unavailable();
    }
  }
  async function playerStore(request, body) {
    const action = body.action;
    let operation = 'invox_player_commerce_state';
    let args = {};
    if (action === 'player-store-state') {
      if (unexpectedFields(body, [])) throw invalidInput();
    } else if (action === 'player-wishlist-set') {
      if (unexpectedFields(body, ['itemId', 'favorite']) || !validCosmeticId(body.itemId) || typeof body.favorite !== 'boolean') throw invalidInput();
      operation = 'invox_player_wishlist_set';
      args = { p_item_id: body.itemId, p_favorite: body.favorite };
    } else if (action === 'player-redeem-code') {
      if (unexpectedFields(body, ['code'])) throw invalidInput();
      operation = 'invox_player_redeem_code';
      args = { p_code: normalizedRewardCode(body.code) };
    } else if (action === 'player-store-purchase') {
      const { productId, source, expectedPrice, requestId } = body;
      if (unexpectedFields(body, ['productId', 'source', 'expectedPrice', 'requestId'])
        || !['item', 'offer'].includes(source) || typeof productId !== 'string'
        || !(source === 'item' ? validCosmeticId(productId) : UUID.test(productId))
        || !integerInRange(expectedPrice, 0, MAX_REWARD_COINS) || typeof requestId !== 'string' || !UUID.test(requestId)) throw invalidInput();
      operation = 'invox_player_commerce_purchase';
      args = { p_product_id: productId.toLowerCase(), p_source: source, p_expected_price: expectedPrice, p_request_id: requestId };
    } else {
      if (unexpectedFields(body, [])) throw invalidInput();
      operation = 'invox_player_commerce_daily_claim';
    }
    const { epicAccountId } = await authenticatePlayer(request, 'player_store');
    if (action === 'player-redeem-code') await rateLimit(request, 'player_redeem', 60, 12, epicAccountId);
    if (action === 'player-store-purchase') await rateLimit(request, 'player_store_purchase', 60, 24, epicAccountId);
    if (action === 'player-daily-claim') await rateLimit(request, 'player_daily_claim', 60, 12, epicAccountId);
    const lookup = await service.rpc('invox_epic_player_id', { p_epic_account_id: epicAccountId });
    if (lookup.error) throw unavailable();
    if (lookup.data === null) throw storeFailure('account_not_initialized');
    if (typeof lookup.data !== 'string' || !UUID.test(lookup.data)) throw unavailable();
    const data = resultData(await service.rpc(operation, { p_player_id: lookup.data, ...args }));
    if (action === 'player-store-purchase') {
      if (data.status !== 'purchased') throw storeFailure(data.status);
      if (!integerInRange(data.coins, 0, MAX_PLAYER_COINS) || !validStoreItemIds(data.itemIds)
        || data.productId !== args.p_product_id || data.source !== args.p_source || data.price !== args.p_expected_price) throw unavailable();
      return { coins: data.coins, itemIds: data.itemIds, productId: data.productId, source: data.source, price: data.price };
    }
    if (action === 'player-daily-claim') {
      if (data.status !== 'claimed') throw storeFailure(data.status);
      if (!integerInRange(data.coins, 0, MAX_PLAYER_COINS) || typeof data.date !== 'string'
        || !CALENDAR_DATE.test(data.date) || typeof data.newlyClaimed !== 'boolean') throw unavailable();
      return { coins: data.coins, reward: rewardOutput(data.reward), date: data.date, newlyClaimed: data.newlyClaimed };
    }
    if (data.status !== 'active') throw storeFailure(data.status);
    if (action === 'player-store-state') return commercePlayerOutput(data);
    const state = playerStoreOutput(data);
    return action === 'player-redeem-code' ? { ...state, reward: rewardOutput(data.reward) } : state;
  }
  async function rewardAdminRpc(name, args) {
    const result = await service.rpc(name, args);
    if (result.error?.code === '42501') throw fault('forbidden', 'Sua conta não tem acesso a esta ação.', 403);
    if (['22023', '22007', '22008'].includes(result.error?.code)) throw invalidInput();
    return resultData(result);
  }
  async function adminBirthday(body, admin) {
    const account = body.action.startsWith('admin-player-');
    const save = body.action.endsWith('-set');
    const fields = account ? (save ? ['playerId', 'day', 'month'] : ['playerId']) : (save ? ['enabled', 'coins'] : []);
    if (unexpectedFields(body, fields)) throw invalidInput();
    const args = { p_admin_id: admin.user_id };
    let operation;
    if (account) {
      if (typeof body.playerId !== 'string' || !UUID.test(body.playerId) || (save && !nullableBirthdayDate(body.day, body.month))) throw invalidInput();
      args.p_player_id = body.playerId;
      operation = save ? 'invox_admin_player_birthday_set' : 'invox_admin_player_birthday';
      if (save) Object.assign(args, { p_day: body.day, p_month: body.month });
    } else {
      if (save && (typeof body.enabled !== 'boolean' || !integerInRange(body.coins, body.enabled ? 1 : 0, MAX_REWARD_COINS))) throw invalidInput();
      operation = save ? 'invox_admin_birthday_settings_set' : 'invox_admin_birthday_settings';
      if (save) Object.assign(args, { p_enabled: body.enabled, p_coins: body.coins });
    }
    const result = await service.rpc(operation, args);
    if (result.error?.code === 'P0002') throw fault('player_not_found', 'Jogador não encontrado.', 404);
    if (result.error?.code === '42501') throw fault('forbidden', 'Sua conta não tem acesso a esta ação.', 403);
    if (result.error?.code === '22023') throw invalidInput();
    const data = resultData(result);
    if (data.status !== (save ? 'saved' : 'active')) throw unavailable();
    return account ? { birthday: birthdayDateOutput(data.birthday) } : { settings: birthdaySettingsOutput(data.settings) };
  }
  async function adminCommerce(body, admin) {
    const p_admin_id = admin.user_id;
    switch (body.action) {
      case 'admin-commerce-state': {
        if (unexpectedFields(body, [])) throw invalidInput();
        const data = await rewardAdminRpc('invox_admin_commerce_state', { p_admin_id });
        if (data.status !== 'active') throw storeFailure(data.status);
        return commerceStateOutput(data, MAX_COSMETICS);
      }
      case 'admin-commerce-price-set': {
        const { itemId, price, visible } = body;
        if (unexpectedFields(body, ['itemId', 'price', 'visible']) || !validCosmeticId(itemId) || typeof visible !== 'boolean'
          || (price === null ? visible : !integerInRange(price, 0, MAX_REWARD_COINS))) throw invalidInput();
        const data = await rewardAdminRpc('invox_admin_commerce_price_set',
          { p_admin_id, p_item_id: itemId, p_price: price, p_visible: visible });
        if (data.status !== 'saved') throw storeFailure(data.status);
        const saved = commercePriceOutput(data.price);
        if (saved.itemId !== itemId || saved.price !== price || saved.visible !== visible) throw unavailable();
        return { price: saved };
      }
      case 'admin-commerce-offer-save': {
        const { id = null, title, kind, itemIds, price, active, startsAt = null, endsAt = null } = body;
        if (unexpectedFields(body, ['id', 'title', 'kind', 'itemIds', 'price', 'active', 'startsAt', 'endsAt'])
          || !optionalUuid(id) || !boundedText(title, 96) || !title.trim() || !['bundle', 'promotion'].includes(kind)
          || !validStoreItemIds(itemIds) || !integerInRange(price, 0, MAX_REWARD_COINS) || typeof active !== 'boolean'
          || !optionalStoreDate(startsAt) || !optionalStoreDate(endsAt)
          || (startsAt && endsAt && Date.parse(startsAt) >= Date.parse(endsAt))) throw invalidInput();
        const data = await rewardAdminRpc('invox_admin_commerce_offer_save', {
          p_admin_id, p_offer_id: id, p_title: title.trim(), p_kind: kind, p_item_ids: itemIds,
          p_price: price, p_active: active, p_starts_at: startsAt, p_ends_at: endsAt,
        });
        if (data.status !== 'saved') throw storeFailure(data.status);
        return { offer: commerceOfferOutput(data.offer) };
      }
      case 'admin-commerce-daily-set': {
        const { enabled, coins, itemId = null } = body;
        if (unexpectedFields(body, ['enabled', 'coins', 'itemId']) || typeof enabled !== 'boolean'
          || !integerInRange(coins, 0, MAX_REWARD_COINS) || (itemId !== null && !validCosmeticId(itemId))
          || (enabled && coins === 0 && itemId === null)) throw invalidInput();
        const data = await rewardAdminRpc('invox_admin_commerce_daily_set',
          { p_admin_id, p_enabled: enabled, p_coins: coins, p_item_id: itemId });
        if (data.status !== 'saved') throw storeFailure(data.status);
        return { dailyReward: dailyRewardOutput(data.dailyReward) };
      }
      default: throw invalidInput();
    }
  }
  async function adminRewardCodesList(body, admin) {
    const { cursor = null, limit = 50 } = body;
    if (unexpectedFields(body, ['cursor', 'limit']) || !optionalUuid(cursor) || !integerInRange(limit, 1, 100)) throw invalidInput();
    const data = await rewardAdminRpc('invox_admin_reward_codes_list',
      { p_admin_id: admin.user_id, p_cursor: cursor, p_limit: limit });
    if (!Array.isArray(data.codes) || data.codes.length > limit || !optionalUuid(data.nextCursor)) throw unavailable();
    return { codes: data.codes.map(rewardCodeOutput), nextCursor: data.nextCursor };
  }
  async function adminRewardCodeSave(body, admin) {
    const { id = null, coins, itemId = null, allItems = false, active, expiresAt = null, maxUses = null } = body;
    if (unexpectedFields(body, ['id', 'code', 'coins', 'itemId', 'allItems', 'active', 'expiresAt', 'maxUses'])
      || !optionalUuid(id) || !integerInRange(coins, 0, MAX_REWARD_COINS)
      || !(itemId === null || validCosmeticId(itemId)) || typeof allItems !== 'boolean'
      || (allItems && itemId !== null) || (coins === 0 && itemId === null && !allItems)
      || typeof active !== 'boolean' || !(maxUses === null || integerInRange(maxUses, 1, 1000000))
      || (expiresAt !== null && (!validTimestamp(expiresAt) || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$/.test(expiresAt)))) throw invalidInput();
    const code = normalizedRewardCode(body.code);
    const data = await rewardAdminRpc('invox_admin_reward_code_save', {
      p_admin_id: admin.user_id, p_id: id, p_code: code, p_coins: coins, p_item_id: itemId,
      p_active: active, p_expires_at: expiresAt, p_max_uses: maxUses,
      ...(allItems ? { p_all_items: true } : {}),
    });
    if (data.status !== 'saved') throw storeFailure(data.status);
    const saved = rewardCodeOutput(data.code);
    if (saved.code !== code || Boolean(saved.allItems) !== allItems || (id !== null && saved.id !== id.toLowerCase())) throw unavailable();
    return { code: saved };
  }
  async function adminRewardCodeRedemptions(body, admin) {
    const { codeId, cursor = null, limit = 50 } = body;
    if (unexpectedFields(body, ['codeId', 'cursor', 'limit'])
      || typeof codeId !== 'string' || !UUID.test(codeId) || !optionalUuid(cursor) || !integerInRange(limit, 1, 100)) throw invalidInput();
    const data = await rewardAdminRpc('invox_admin_reward_code_redemptions',
      { p_admin_id: admin.user_id, p_code_id: codeId, p_cursor: cursor, p_limit: limit });
    if (data.status !== 'listed') throw storeFailure(data.status);
    if (!Array.isArray(data.redemptions) || data.redemptions.length > limit || !optionalUuid(data.nextCursor)) throw unavailable();
    const redemptions = data.redemptions.map(row => {
      if (typeof row?.id !== 'string' || !UUID.test(row.id) || typeof row.playerId !== 'string' || !UUID.test(row.playerId)
        || !boundedText(row.displayName, 32) || !row.displayName || !validTimestamp(row.createdAt)) throw unavailable();
      return { id: row.id, playerId: row.playerId, displayName: row.displayName, createdAt: row.createdAt, ...rewardOutput(row) };
    });
    return { redemptions, nextCursor: data.nextCursor };
  }
  async function playerAdminRpc(name, args) {
    const result = await service.rpc(name, args);
    if (result.error?.code === '42501') throw fault('forbidden', 'Sua conta não tem acesso a esta ação.', 403);
    if (result.error?.code === 'P0002') throw fault('player_not_found', 'Conta não encontrada.', 404);
    if (result.error?.code === '22023') throw invalidInput();
    return resultData(result);
  }
  async function listPlayers(body, admin) {
    const { query = '', limit = 50, after = null } = body;
    if (typeof query !== 'string' || Array.from(query.trim()).length > 80 || /[\x00-\x1f\x7f]/.test(query)
      || !Number.isInteger(limit) || limit < 1 || limit > 100 || (after !== null && (typeof after !== 'string' || !UUID.test(after)))) throw invalidInput();
    const result = await playerAdminRpc('invox_admin_players_list', { p_admin_id: admin.user_id, p_query: query.trim(), p_limit: limit, p_after: after });
    if (!Array.isArray(result.players) || result.players.length > limit
      || (result.nextCursor !== null && (typeof result.nextCursor !== 'string' || !UUID.test(result.nextCursor)))) throw unavailable();
    return { players: result.players.map(adminPlayerOutput), nextCursor: result.nextCursor };
  }
  async function setPlayerBan(body, admin) {
    const { playerId, banned, reason = '' } = body;
    if (typeof playerId !== 'string' || !UUID.test(playerId) || typeof banned !== 'boolean' || typeof reason !== 'string'
      || Array.from(reason.trim()).length > 240 || /[\x00-\x1f\x7f]/.test(reason)) throw invalidInput();
    const status = banned ? 'banned' : 'active';
    const result = await playerAdminRpc('invox_admin_player_set_banned', { p_admin_id: admin.user_id, p_user_id: playerId, p_banned: banned, p_reason: reason.trim() });
    const account = adminPlayerOutput(result.account);
    if (result.status !== status || account.id !== playerId.toLowerCase() || Boolean(account.bannedAt) !== banned) throw unavailable();
    return { status, account };
  }
  async function cosmeticAdminRpc(name, args) {
    const result = await service.rpc(name, args);
    const { code, message } = result.error || {};
    if (code === '42501') throw fault('forbidden', 'Sua conta não tem acesso a esta ação.', 403);
    if (code === 'P0002') throw fault('inventory_not_found', 'Conta ou item não encontrado.', 404);
    if (code === '22023') throw invalidInput();
    if (code === '23505' && message === 'invox_request_conflict') throw fault('request_conflict', 'Esta solicitação já tem outros dados. Atualize o inventário e tente novamente.', 409);
    if (code === '55000' && message === 'invox_account_banned') throw fault('account_banned', 'Restaure o acesso desta conta para alterar seu inventário.', 409);
    if (code === '55000' && message === 'invox_starter_item') throw fault('starter_item', 'O acesso aos itens iniciais é definido pelo catálogo.', 409);
    return resultData(result);
  }
  async function adminCosmeticsList(body, admin) {
    const { query = '', limit = 50, after = null } = body;
    if (unexpectedFields(body, ['query', 'limit', 'after']) || !boundedText(query, 80) || !Number.isInteger(limit) || limit < 1 || limit > 100
      || (after !== null && !validCosmeticId(after))) throw invalidInput();
    const data = await cosmeticAdminRpc('invox_admin_cosmetics_list', { p_admin_id: admin.user_id, p_query: query.trim(), p_limit: limit, p_after: after });
    if (!validRevision(data.catalogRevision) || (data.nextCursor !== null && !validCosmeticId(data.nextCursor))) throw unavailable();
    return { catalogRevision: data.catalogRevision, items: cosmeticList(data.items, limit), nextCursor: data.nextCursor };
  }
  async function adminPlayerCosmetics(body, admin) {
    if (unexpectedFields(body, ['playerId']) || typeof body.playerId !== 'string' || !UUID.test(body.playerId)) throw invalidInput();
    const data = await cosmeticAdminRpc('invox_admin_player_cosmetics', { p_admin_id: admin.user_id, p_user_id: body.playerId });
    const ownedItemIds = ownedCosmetics(data.ownedItemIds);
    const items = cosmeticList(data.items);
    const ids = new Set(ownedItemIds);
    if (!validRevision(data.inventoryRevision) || items.length !== ids.size || items.some(item => !ids.has(item.id))) throw unavailable();
    return { inventoryRevision: data.inventoryRevision, ownedItemIds, items };
  }
  async function setPlayerCosmetic(body, admin) {
    const { playerId, itemId, owned, requestId, reason = '' } = body;
    if (unexpectedFields(body, ['playerId', 'itemId', 'owned', 'requestId', 'reason'])
      || typeof playerId !== 'string' || !UUID.test(playerId) || !validCosmeticId(itemId) || typeof owned !== 'boolean'
      || typeof requestId !== 'string' || !UUID.test(requestId) || !boundedText(reason, 240)) throw invalidInput();
    const data = await cosmeticAdminRpc('invox_admin_player_cosmetic_set', {
      p_admin_id: admin.user_id, p_user_id: playerId, p_item_id: itemId, p_owned: owned, p_request_id: requestId, p_reason: reason.trim(),
    });
    if (data.itemId !== itemId || typeof data.owned !== 'boolean' || typeof data.changed !== 'boolean'
      || typeof data.replayed !== 'boolean' || !validRevision(data.inventoryRevision)) throw unavailable();
    return { itemId, owned: data.owned, changed: data.changed, replayed: data.replayed, inventoryRevision: data.inventoryRevision };
  }
  async function updateCosmetic(body, admin) {
    const { itemId, rarity, source, active, requestId, reason = '' } = body;
    if (unexpectedFields(body, ['itemId', 'rarity', 'source', 'active', 'requestId', 'reason'])
      || !validCosmeticId(itemId) || !COSMETIC_RARITIES.includes(rarity) || !COSMETIC_SOURCES.includes(source) || typeof active !== 'boolean'
      || typeof requestId !== 'string' || !UUID.test(requestId) || !boundedText(reason, 240)) throw invalidInput();
    const data = await cosmeticAdminRpc('invox_admin_cosmetic_update', {
      p_admin_id: admin.user_id, p_item_id: itemId, p_rarity: rarity, p_source: source, p_active: active, p_request_id: requestId, p_reason: reason.trim(),
    });
    const item = cosmeticOutput(data.item);
    if (item.id !== itemId || typeof data.changed !== 'boolean' || typeof data.replayed !== 'boolean' || !validRevision(data.catalogRevision)) throw unavailable();
    return { item, changed: data.changed, replayed: data.replayed, catalogRevision: data.catalogRevision };
  }
  async function adminState(admin) {
    await opportunisticCleanup(admin);
    const [settings, installerRows, feedbackResult, storage, history, announcementRows, downloadCodes, codePool, installerReplacements, players] = await Promise.all([
      getSettings(), installers(), service.from('invox_feedbacks').select(FEEDBACK_COLUMNS).order('created_at', { ascending: false }).order('id', { ascending: false }).limit(200),
      multipartRpc('invox_storage_status', { p_budget_bytes: storageBudgetBytes }),
      multipartRpc('invox_installer_history_list', { p_admin_id: admin.user_id, p_limit: 100 }), announcements(),
      accessRpc('invox_download_codes_list', { p_admin_id: admin.user_id, p_limit: 100 }), downloadCodePool(admin),
      multipartRpc('invox_installer_replacements_list', { p_admin_id: admin.user_id }), playerCounts()
    ]);
    if (!Array.isArray(history) || !Array.isArray(downloadCodes) || !Array.isArray(installerReplacements)) throw unavailable();
    return { admin: { username: admin.username, email: admin.email }, settings: settingsOutput(settings, uploadLimitBytes), installers: installerRows.map(installerOutput), feedbacks: resultData(feedbackResult).map(feedbackOutput), storage, history, announcements: announcementRows.map(announcementOutput), downloadCodes, codePool, installerReplacements, players };
  }
  async function playerCounts() {
    // The optional metric must not make the rest of the admin state unavailable.
    try {
      const { data, error } = await service.rpc('invox_player_counts');
      if (!error && Number.isSafeInteger(data?.total) && Number.isSafeInteger(data?.online)
        && data.online >= 0 && data.total >= data.online) return { total: data.total, online: data.online };
    } catch { /* The admin UI can show that counts are unavailable. */ }
    return null;
  }
  async function playerHeartbeat(request, body) {
    if (typeof body.installationId !== 'string' || !INSTALLATION_UUID.test(body.installationId)
      || Object.keys(body).length !== 2) throw invalidInput();
    await rateLimit(request, 'player_heartbeat', 60, 240);
    const hash = await presenceHash(body.installationId);
    const { error } = await service.rpc('invox_player_heartbeat', { p_installation_hash: hash });
    if (error) throw unavailable();
  }
  function presenceHash(installationId) {
    return sha256(`invox-presence:v1:${installationId}`, cryptography);
  }
  async function login(request, body) {
    await rateLimit(request, 'admin_login', 900, 10);
    const denied = () => fault('unauthorized', 'Usuário ou senha inválidos.', 401);
    if (typeof body.username !== 'string' || typeof body.password !== 'string' || body.password.length < 1 || body.password.length > 128) throw denied();
    const username = body.username.trim().toLowerCase();
    if (!/^[a-z0-9][a-z0-9_.-]{1,31}$/.test(username)) throw denied();
    const result = await service.from('invox_admins').select(ADMIN_COLUMNS).eq('username', username).eq('enabled', true).maybeSingle();
    if (result.error) throw unavailable();
    const admin = result.data;
    if (!admin?.enabled || !admin.user_id) throw denied();
    // Um cliente anon separado evita substituir o token privilegiado do cliente de serviço.
    const client = createAuthClient();
    const signIn = await client.auth.signInWithPassword({ email: admin.email, password: body.password });
    const user = signIn.data?.user, session = signIn.data?.session;
    if (signIn.error || !user || !session?.access_token || !session?.refresh_token || !user.email_confirmed_at || user.id !== admin.user_id || user.email?.trim().toLowerCase() !== admin.email) throw denied();
    return { session: { access_token: session.access_token, refresh_token: session.refresh_token } };
  }
  async function publicState() {
    const [settings, rows] = await Promise.all([getSettings(), installers()]);
    return { visibility: settings.visibility, universalEnabled: settings.download_universal_enabled, version: settings.version, releaseNotes: settings.release_notes, platforms: PLATFORMS.map(platform => {
      const item = rows.find(row => row.platform === platform);
      return { platform, available: Boolean(item), ...(item ? { fileName: item.file_name, size: Number(item.size), version: item.version } : {}) };
    }) };
  }
  async function gameState() {
    const [settings, rows, active] = await Promise.all([getSettings(), installers(), announcements(true)]);
    return { version: settings.version, visibility: settings.visibility, universalEnabled: settings.download_universal_enabled, releaseNotes: settings.release_notes, installers: PLATFORMS.map(platform => {
      const item = rows.find(row => row.platform === platform);
      return { platform, available: Boolean(item), ...(item ? { fileName: item.file_name, size: Number(item.size), version: item.version, updatedAt: item.updated_at } : {}) };
    }), announcements: active.map(item => ({ id: item.id, title: item.title, message: item.message, publishedAt: item.published_at })) };
  }
  async function noticeInstallationTime(body) {
    const requestTime = Date.parse(now());
    const valid = value => Number.isSafeInteger(value) && value > 0 && value <= requestTime;
    if (body.installedAtMs !== undefined) return valid(body.installedAtMs) ? body.installedAtMs : null;
    if (typeof body.installationId !== 'string' || !INSTALLATION_UUID.test(body.installationId)) return null;
    try {
      const hash = await presenceHash(body.installationId);
      const result = await service.from('invox_player_presence').select('first_seen_at').eq('installation_hash', hash).maybeSingle();
      const firstSeen = Date.parse(result.data?.first_seen_at);
      return !result.error && valid(firstSeen) ? firstSeen : null;
    } catch {
      return null;
    }
  }
  async function gameStateForInstallation(body) {
    const state = await cachedPublic('game-state', gameState);
    const installed = state.announcements.length ? await noticeInstallationTime(body) : null;
    return { ...state, announcementsScoped: true, announcements: installed === null ? [] :
      state.announcements.filter(item => Date.parse(item.publishedAt) >= installed) };
  }
  async function downloadWithCode(body) {
    if (typeof body.code !== 'string') throw invalidInput();
    const normalized = body.code.trim().toUpperCase();
    if (!ACCESS_CODE.test(normalized)) throw fault('invalid_code', 'Código de acesso inválido.', 403);
    const requestId = uploadId(body.requestId).toLowerCase(), codeHash = await sha256(normalized, cryptography);
    const prepared = await accessRpc('invox_prepare_code_download', { p_code_hash: codeHash, p_request_id: requestId, p_platform: body.platform });
    if (typeof prepared.committed !== 'boolean' || !UUID.test(prepared.codeId) || prepared.requestId !== requestId || !Number.isSafeInteger(prepared.modeGeneration) || prepared.modeGeneration < 1) throw unavailable();
    const published = publishedInstaller(prepared.installer);
    let signedUrl, ticket = null, ticketHash = null;
    if (published.multipart_upload_id) {
      ticket = await deriveAccessSecret('invox-code-ticket:v1:' + prepared.codeId + ':' + requestId + ':' + body.platform);
      ticketHash = await sha256(ticket, cryptography);
      if (prepared.committed && prepared.ticketHash !== ticketHash) throw fault('download_expired', 'Esta autorização não pode ser retomada. Inicie uma nova tentativa.', 401);
      const part = prepared.firstPart;
      if (!part || part.index !== 0 || !SHA256.test(part.sha256) || part.size !== Math.min(PART_LIMIT, published.size)
        || part.path !== `uploads/${published.multipart_upload_id}/000-${part.sha256}.part`) throw unavailable();
      const probe = resultData(await service.storage.from(PART_BUCKET).createSignedUrl(part.path, 60));
      signedStorageURL(probe.signedUrl, false, PART_BUCKET);
    } else {
      const signed = resultData(await service.storage.from(BUCKET).createSignedUrl(published.path, 60, { download: published.file_name }));
      signedUrl = signedStorageURL(signed.signedUrl);
    }
    // Signing is performed before this transaction. A failed signature cannot
    // spend a code. The transaction binds exactly one immutable logical grant.
    const grant = await accessRpc('invox_commit_code_download', {
      p_code_hash: codeHash, p_request_id: requestId, p_platform: body.platform, p_mode_generation: prepared.modeGeneration,
      p_installer: prepared.installer, p_ticket_hash: ticketHash
    });
    if (published.multipart_upload_id) {
      if (grant.kind !== 'multipart' || grant.fileName !== published.file_name || grant.size !== published.size || grant.sha256 !== published.sha256
        || !Array.isArray(grant.parts) || grant.parts.length !== Math.ceil(published.size / PART_LIMIT) || !Number.isFinite(Date.parse(grant.expiresAt))) throw unavailable();
      return { kind: 'multipart', ticket, fileName: grant.fileName, size: grant.size, sha256: grant.sha256, expiresAt: grant.expiresAt, parts: grant.parts };
    }
    if (grant.kind !== 'legacy' || grant.fileName !== published.file_name) throw unavailable();
    return { url: signedUrl, fileName: grant.fileName, expiresIn: 60 };
  }
  async function download(request, body) {
    if (!PLATFORMS.includes(body.platform)) throw invalidInput();
    await rateLimit(request, 'download', 60, 30);
    const settings = await getSettings();
    let accessSession = null;
    let passwordFingerprint = null;
    let suppliedPassword = body.password, verifiedPassword = false, checkedPassword = false;
    const unified = body.accessCode !== undefined;
    if (settings.visibility === 'private') {
      await rateLimit(request, 'private_download', 900, 10);
      if (unified) {
        if (typeof body.accessCode !== 'string' || body.accessCode.length > 128) throw invalidInput();
        suppliedPassword = body.accessCode;
        // A valid universal key keeps its meaning even when it resembles a token.
        if (suppliedPassword && settings.download_universal_enabled && typeof settings.download_password_hash === 'string') {
          checkedPassword = true;
          verifiedPassword = await passwordMatches(suppliedPassword, settings.download_password_hash, cryptography);
        }
        if (!verifiedPassword && ACCESS_CODE.test(suppliedPassword.trim().toUpperCase())) {
          return { ...await downloadWithCode({ ...body, code: suppliedPassword }), accessMethod: 'code' };
        }
        if (!verifiedPassword && !settings.download_universal_enabled) throw fault('invalid_code', 'Código de acesso inválido.', 403);
      } else if (body.code !== undefined) return { ...await downloadWithCode(body), accessMethod: 'code' };
      if (!settings.download_universal_enabled) throw fault('universal_disabled', 'A chave universal está desativada. Use um código de acesso.', 401);
      if (!unified && body.accessToken !== undefined && (typeof body.accessToken !== 'string' || body.accessToken.length > 64)) throw invalidInput();
      if (typeof settings.download_password_hash !== 'string') throw unavailable();
      passwordFingerprint = await sha256(settings.download_password_hash, cryptography);
      if (!unified && typeof body.accessToken === 'string' && DOWNLOAD_TOKEN.test(body.accessToken)) {
        const tokenHash = await sha256(body.accessToken, cryptography);
        const result = await service.from('invox_download_sessions').select('password_fingerprint,access_generation,expires_at').eq('token_hash', tokenHash).maybeSingle();
        if (result.error) throw unavailable();
        const expiry = Date.parse(result.data?.expires_at);
        if (result.data?.password_fingerprint === passwordFingerprint && result.data?.access_generation === settings.download_access_generation && Number.isFinite(expiry) && expiry > Date.parse(now())) {
          accessSession = { token: body.accessToken, expiresAt: result.data.expires_at };
        }
      }
      if (!accessSession) {
        if (typeof suppliedPassword !== 'string' || suppliedPassword.length === 0) throw fault('password_required', unified ? 'Informe o código de acesso.' : 'Informe a senha de acesso.', 401);
        if (suppliedPassword.length > 128 || (!verifiedPassword && (checkedPassword || !await passwordMatches(suppliedPassword, settings.download_password_hash, cryptography)))) throw fault('invalid_password', unified ? 'Código de acesso incorreto.' : 'Senha de acesso incorreta.', 403);
      }
    }
    const installer = await service.from('invox_installers').select(INSTALLER_COLUMNS).eq('platform', body.platform).maybeSingle();
    if (installer.error) throw unavailable();
    if (!installer.data) throw fault('unavailable', 'Este instalador ainda não está disponível.', 404);
    const published = publishedInstaller(installer.data);
    let multipart = null, data = null;
    if (published.multipart_upload_id) {
      await rateLimit(request, 'multipart_download', 60, 30);
      multipart = await mintMultipartDownload(published.multipart_upload_id, settings);
    } else {
      data = resultData(await service.storage.from(BUCKET).createSignedUrl(published.path, 60, { download: published.file_name }));
      data.signedUrl = signedStorageURL(data.signedUrl);
    }
    if (settings.visibility === 'private' && !accessSession) {
      const token = Array.from(cryptography.getRandomValues(new Uint8Array(32)), byte => byte.toString(16).padStart(2, '0')).join('');
      const expiresAt = await accessRpc('invox_issue_universal_session', {
        p_token_hash: await sha256(token, cryptography), p_password_fingerprint: passwordFingerprint, p_access_generation: settings.download_access_generation
      });
      if (typeof expiresAt !== 'string' || !Number.isFinite(Date.parse(expiresAt)) || Date.parse(expiresAt) <= Date.parse(now())) throw unavailable();
      accessSession = { token, expiresAt };
    }
    if (multipart) return { ...multipart, ...(accessSession ? { accessSession, accessMethod: 'universal' } : {}) };
    if (settings.visibility === 'private') {
      if (!await accessRpc('invox_authorize_universal_legacy', { p_access_generation: settings.download_access_generation, p_platform: body.platform })) throw unavailable();
    } else if (!await recordAnalytics('download', null, body.platform)) throw unavailable();
    return { url: data.signedUrl, fileName: published.file_name, expiresIn: 60, ...(accessSession ? { accessSession, accessMethod: 'universal' } : {}) };
  }
  async function mintMultipartDownload(id, settings, admin = null) {
    const ticket = opaqueToken();
    const data = await multipartRpc('invox_mint_multipart_download', { p_upload_id: id, p_token_hash: await sha256(ticket, cryptography), p_access_generation: settings.download_access_generation, p_preview: Boolean(admin), p_admin_id: admin?.user_id || null });
    if (data.kind !== 'multipart' || !Array.isArray(data.parts) || data.parts.length < 1 || data.parts.length > 77 || !Number.isSafeInteger(data.size) || data.size > UPLOAD_LIMIT || !SHA256.test(data.sha256) || !Number.isFinite(Date.parse(data.expiresAt))) throw unavailable();
    return { kind: 'multipart', ticket, fileName: data.fileName, size: data.size, sha256: data.sha256, expiresAt: data.expiresAt, parts: data.parts };
  }
  async function downloadPart(request, body) {
    if (typeof body.ticket !== 'string' || !DOWNLOAD_TOKEN.test(body.ticket)) throw invalidInput();
    const index = partIndex(body.index), tokenHash = await sha256(body.ticket, cryptography);
    await rateLimit(request, 'download_part', 60, 360);
    const part = await multipartRpc('invox_download_multipart_part', { p_token_hash: tokenHash, p_index: index });
    if (typeof part.uploadId !== 'string' || !UUID.test(part.uploadId) || part.path !== `uploads/${part.uploadId}/${String(index).padStart(3, '0')}-${part.sha256}.part` || part.index !== index || !Number.isSafeInteger(part.size) || part.size < 1 || part.size > PART_LIMIT || !SHA256.test(part.sha256)) throw unavailable();
    const data = resultData(await service.storage.from(PART_BUCKET).createSignedUrl(part.path, 60));
    data.signedUrl = signedStorageURL(data.signedUrl, false, PART_BUCKET);
    if (!await multipartRpc('invox_count_multipart_download', { p_token_hash: tokenHash })) throw unavailable();
    return { url: data.signedUrl, expiresIn: 60, index, size: part.size, sha256: part.sha256 };
  }
  async function logoutDownload(request, body) {
    if (body.accessToken === undefined || body.accessToken === '') return { cleared: true };
    if (typeof body.accessToken !== 'string' || body.accessToken.length > 64) throw invalidInput();
    if (!DOWNLOAD_TOKEN.test(body.accessToken)) return { cleared: true };
    await rateLimit(request, 'download_logout', 60, 60);
    const result = await service.from('invox_download_sessions').delete().eq('token_hash', await sha256(body.accessToken, cryptography));
    if (result.error) throw unavailable();
    return { cleared: true };
  }
  async function feedback(request, body, withContact = false) {
    await rateLimit(request, 'feedback', 3600, 5);
    if (typeof body.name !== 'string' || typeof body.message !== 'string' || (body.website !== undefined && (typeof body.website !== 'string' || body.website !== ''))) throw invalidInput();
    const name = body.name.trim(), message = body.message.trim();
    const kind = body.kind === undefined ? 'feedback' : body.kind;
    const source = body.source === undefined ? 'site' : body.source;
    if (Array.from(name).length < 2 || Array.from(name).length > 80 || Array.from(message).length < 10 || Array.from(message).length > 2000 || !['feedback', 'suggestion'].includes(kind) || !['site', 'game'].includes(source)) throw invalidInput();
    const row = { name, message, kind, source };
    if (withContact) {
      if (source !== 'game' || body.contactConsent !== true || typeof body.contact !== 'string'
        || body.contact.length > 400 || /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(body.contact)) throw invalidInput();
      const contact = body.contact.trim();
      const length = Array.from(contact).length;
      if (length < 3 || length > 200) throw invalidInput();
      Object.assign(row, { contact });
    }
    const data = resultData(await service.from('invox_feedbacks').insert(row).select('id').single());
    return { id: data.id };
  }
  async function saveAccess(body) {
    if (!['public', 'private'].includes(body.visibility) || (body.password !== undefined && typeof body.password !== 'string')
      || (body.universalEnabled !== undefined && typeof body.universalEnabled !== 'boolean')) throw invalidInput();
    const current = await getSettings();
    const universalEnabled = body.universalEnabled === undefined ? current.download_universal_enabled : body.universalEnabled;
    const password = body.password || '';
    let hash = current.download_password_hash;
    if (body.visibility === 'public') hash = null;
    else if (password) {
      if (password.length < 8 || password.length > 128 || !password.trim()) throw fault('invalid_input', 'Use uma senha de acesso com 8 a 128 caracteres.');
      hash = await passwordHash(password, cryptography);
    } else if (universalEnabled && !hash) throw fault('invalid_input', 'Defina uma chave universal ou desative-a para usar apenas códigos.');
    const result = await service.from('invox_site_settings').update({ visibility: body.visibility, download_universal_enabled: universalEnabled, download_password_hash: hash, updated_at: now() }).eq('id', true).select(SETTINGS_COLUMNS).single();
    const output = settingsOutput(resultData(result), uploadLimitBytes);
    invalidatePublic();
    return output;
  }
  async function updateFeedback(body) {
    if (typeof body.id !== 'string' || !UUID.test(body.id) || !['new', 'answered'].includes(body.status) || typeof body.note !== 'string' || body.note.length > 5000) throw invalidInput();
    const result = await service.from('invox_feedbacks').update({ status: body.status, note: body.note, updated_at: now() }).eq('id', body.id).select(FEEDBACK_COLUMNS).maybeSingle();
    if (result.error) throw unavailable();
    if (!result.data) throw fault('not_found', 'Este feedback não foi encontrado.', 404);
    return feedbackOutput(result.data);
  }
  async function saveAnnouncement(request, body, admin) {
    if (typeof body.title !== 'string' || typeof body.message !== 'string') throw invalidInput();
    const title = body.title.trim(), message = body.message.trim();
    if (Array.from(title).length < 1 || Array.from(title).length > 100 || Array.from(message).length < 1 || Array.from(message).length > 2000) throw invalidInput();
    await rateLimit(request, 'announcement_publish', 60, 10);
    const data = resultData(await service.from('invox_announcements').insert({ title, message, active: true, published_at: now(), updated_at: now(), created_by: admin.user_id }).select(ANNOUNCEMENT_COLUMNS).single());
    invalidatePublic();
    return announcementOutput(data);
  }
  async function setAnnouncementActive(body) {
    if (typeof body.id !== 'string' || !UUID.test(body.id) || typeof body.active !== 'boolean') throw invalidInput();
    const result = await service.from('invox_announcements').update({ active: body.active, updated_at: now() }).eq('id', body.id).select(ANNOUNCEMENT_COLUMNS).maybeSingle();
    if (result.error) throw unavailable();
    if (!result.data) throw fault('not_found', 'Este recado não foi encontrado.', 404);
    invalidatePublic();
    return announcementOutput(result.data);
  }
  async function createMultipartUpload(body, admin) {
    await opportunisticCleanup(admin);
    const file = fileManifest(body, false, UPLOAD_LIMIT), version = versionValue(body.version);
    if (typeof body.sha256 !== 'string' || !SHA256.test(body.sha256) || !Array.isArray(body.parts) || body.parts.length !== Math.ceil(file.size / PART_LIMIT)) throw invalidInput();
    const parts = body.parts.map((part, index) => {
      const size = Math.min(PART_LIMIT, file.size - index * PART_LIMIT);
      if (!part || part.index !== index || part.size !== size || typeof part.sha256 !== 'string' || !SHA256.test(part.sha256)) throw invalidInput();
      return { index, size, sha256: part.sha256 };
    });
    return multipartRpc('invox_create_multipart_upload', { p_admin_id: admin.user_id, p_platform: file.platform, p_file_name: file.fileName, p_size: file.size, p_version: version,
      p_sha256: body.sha256, p_manifest_sha256: await sha256(JSON.stringify(parts), cryptography), p_parts: parts, p_budget_bytes: storageBudgetBytes });
  }
  async function multipartPart(admin, id, index) {
    const part = await multipartRpc('invox_multipart_part', { p_admin_id: admin.user_id, p_upload_id: id, p_index: index });
    const expectedPath = `uploads/${id}/${String(index).padStart(3, '0')}-${part.sha256}.part`;
    if (part.path !== expectedPath || !SHA256.test(part.sha256) || !Number.isSafeInteger(part.size) || part.size < 1 || part.size > PART_LIMIT) throw unavailable();
    return part;
  }
  async function verifyMultipartPart(admin, id, index, part) {
    if (!part.objectId || Number(part.objectSize) !== part.size || typeof part.objectVersion !== 'string') throw fault('integrity_error', 'Uma parte não terminou de ser enviada ou possui tamanho diferente. Envie-a novamente.');
    if (part.verified_at && part.verified_object_id === part.objectId && part.verified_object_version === part.objectVersion && part.verified_sha256 === part.sha256) return true;
    const blob = resultData(await service.storage.from(PART_BUCKET).download(part.path));
    if (blob.size !== part.size || blob.size > PART_LIMIT) throw fault('integrity_error', 'Uma parte possui tamanho diferente. Envie-a novamente.');
    const buffer = await blob.arrayBuffer();
    if (buffer.byteLength !== part.size) throw fault('integrity_error', 'Uma parte possui tamanho diferente. Envie-a novamente.');
    const hash = Array.from(new Uint8Array(await cryptography.subtle.digest('SHA-256', buffer)), byte => byte.toString(16).padStart(2, '0')).join('');
    if (hash !== part.sha256) throw fault('integrity_error', 'Uma parte não passou na verificação de integridade. Envie-a novamente.');
    const current = await multipartPart(admin, id, index);
    if (current.objectId !== part.objectId || current.objectVersion !== part.objectVersion || current.objectSize !== part.objectSize) throw fault('upload_changed', 'Esta parte foi alterada durante a verificação. Tente novamente.', 409);
    if (!await multipartRpc('invox_confirm_multipart_part', { p_admin_id: admin.user_id, p_upload_id: id, p_index: index, p_object_id: part.objectId, p_object_version: part.objectVersion, p_sha256: hash })) throw unavailable();
    return true;
  }
  async function multipartPartUpload(body, admin) {
    const id = uploadId(body.uploadId), index = partIndex(body.index), part = await multipartPart(admin, id, index);
    if (part.objectId) {
      try { await verifyMultipartPart(admin, id, index, part); return { completed: true, index }; }
      catch (error) {
        if (!SAFE_FAULTS.has(error) || error.code !== 'integrity_error' || !['uploading', 'ready'].includes(part.uploadStatus)) throw error;
        const removed = await service.storage.from(PART_BUCKET).remove([part.path]); if (removed.error) throw unavailable();
      }
    }
    await multipartRpc('invox_multipart_upload_ticket', { p_admin_id: admin.user_id, p_upload_id: id, p_index: index, p_budget_bytes: storageBudgetBytes }, true);
    const data = resultData(await service.storage.from(PART_BUCKET).createSignedUploadUrl(part.path, { upsert: false }));
    if (typeof data.token !== 'string' || !data.token || typeof data.signedUrl !== 'string' || !data.signedUrl) throw unavailable();
    return { completed: false, path: part.path, token: data.token, signedUrl: data.signedUrl, bucket: PART_BUCKET };
  }
  async function confirmMultipartPart(body, admin) {
    const id = uploadId(body.uploadId), index = partIndex(body.index);
    await verifyMultipartPart(admin, id, index, await multipartPart(admin, id, index));
    return { index, verified: true };
  }
  async function cleanupMultipartUpload(body, admin) {
    const id = uploadId(body.uploadId), data = await multipartRpc('invox_cancel_multipart_upload', { p_admin_id: admin.user_id, p_upload_id: id });
    if (!Array.isArray(data.paths) || data.paths.length > 77 || data.paths.some(path => typeof path !== 'string' || !path.startsWith(`uploads/${id}/`) || !/^uploads\/[a-f0-9-]{36}\/[0-9]{3}-[a-f0-9]{64}\.part$/.test(path))) throw unavailable();
    if (data.paths.length) { const removed = await service.storage.from(PART_BUCKET).remove(data.paths); if (removed.error) throw unavailable(); }
    return { ...await multipartRpc('invox_finish_multipart_cleanup', { p_admin_id: admin.user_id, p_upload_id: id }), removedParts: data.paths.length };
  }
  async function prepareInstallerReplacement(body, admin) {
    if (body.confirm !== true || !PLATFORMS.includes(body.platform) || !body.replacement || typeof body.replacement !== 'object') throw invalidInput();
    const historyId = uploadId(body.expectedHistoryId).toLowerCase();
    const file = fileManifest({ ...body.replacement, platform: body.platform }, false, UPLOAD_LIMIT), version = versionValue(body.replacement.version);
    let plan = await multipartRpc('invox_prepare_installer_replacement', { p_admin_id: admin.user_id, p_platform: body.platform, p_history_id: historyId,
      p_file_name: file.fileName, p_size: file.size, p_version: version, p_budget_bytes: storageBudgetBytes });
    invalidatePublic();
    if (plan.replacement?.historyId !== historyId || plan.replacement?.platform !== body.platform || typeof plan.replacementPending !== 'boolean'
      || !Array.isArray(plan.paths) || plan.paths.length < 1 || plan.paths.length > 77 || ![BUCKET, PART_BUCKET].includes(plan.bucket)) throw unavailable();
    if (plan.bucket === PART_BUCKET) {
      if (!UUID.test(plan.uploadId) || plan.paths.some(path => typeof path !== 'string' || !new RegExp('^uploads/' + plan.uploadId + '/[0-9]{3}-[a-f0-9]{64}\\.part$').test(path))) throw unavailable();
    } else if (plan.paths.length !== 1 || typeof plan.paths[0] !== 'string' || !plan.paths[0].startsWith(body.platform + '/') || /[\\\x00-\x1f\x7f]/.test(plan.paths[0]) || plan.paths[0].split('/').some(part => !part || part === '.' || part === '..')) throw unavailable();
    if (plan.replacementPending) {
      const deadline = Date.now() + 45000;
      for (let offset = 0; offset < plan.paths.length; offset += 4) {
        // Existing signed uploads are insert-only. Tiny occupied paths fence late
        // TUS retries while releasing the original bytes through Storage API.
        const results = await Promise.allSettled(plan.paths.slice(offset, offset + 4).map(path => service.storage.from(plan.bucket).upload(path, new Uint8Array([0]), { upsert: true, contentType: 'application/octet-stream', cacheControl: '0' })));
        if (results.some(result => result.status === 'rejected' || result.value?.error) || Date.now() >= deadline) break;
      }
      plan = await multipartRpc('invox_finish_installer_replacement', { p_admin_id: admin.user_id, p_history_id: historyId });
    }
    if (plan.replacement?.historyId !== historyId || typeof plan.replacementPending !== 'boolean' || !Number.isSafeInteger(plan.releasedBytes) || plan.releasedBytes < 0) throw unavailable();
    return { ...await adminState(admin), replacement: plan.replacement, releasedBytes: plan.releasedBytes, replacementPending: plan.replacementPending };
  }
  async function createUpload(body, admin) {
    await opportunisticCleanup(admin);
    const file = fileManifest(body, false, uploadLimitBytes), version = versionValue(body.version);
    const extensionIndex = file.fileName.lastIndexOf('.');
    const extension = file.fileName.slice(extensionIndex);
    const baseName = file.fileName.slice(0, extensionIndex).normalize('NFKD').replace(/[^a-zA-Z0-9_.-]/g, '_');
    const safeName = `${baseName.slice(0, 180 - extension.length) || 'installer'}${extension}`;
    const path = `${file.platform}/${version}/${uuid()}-${safeName}`;
    await multipartRpc('invox_reserve_single_upload', { p_admin_id: admin.user_id, p_path: path, p_platform: file.platform, p_file_name: file.fileName, p_size: file.size, p_version: version, p_budget_bytes: storageBudgetBytes }, true);
    const data = resultData(await service.storage.from(BUCKET).createSignedUploadUrl(path, { upsert: false }));
    if (typeof data.token !== 'string' || !data.token || data.token.length > 4096) throw unavailable();
    return { path, token: data.token, signedUrl: signedStorageURL(data.signedUrl, true) };
  }
  async function updateInstallerVersion(body, admin) {
    if (!PLATFORMS.includes(body.platform)) throw invalidInput();
    await multipartRpc('invox_update_installer_version', { p_admin_id: admin.user_id, p_platform: body.platform, p_version: versionValue(body.version) }, true);
    invalidatePublic();
    return adminState(admin);
  }
  async function saveRelease(body, admin) {
    const version = versionValue(body.version);
    if (typeof body.releaseNotes !== 'string' || body.releaseNotes.length > 5000 || !Array.isArray(body.files) || body.files.length > 3) throw invalidInput();
    const files = body.files.map(file => {
      const fileVersion = file?.version === undefined ? version : versionValue(file.version);
      if (file?.kind !== 'multipart') return { ...fileManifest(file, true, uploadLimitBytes), version: fileVersion };
      const metadata = fileManifest(file, false, UPLOAD_LIMIT);
      if (!SHA256.test(file.sha256)) throw invalidInput();
      return { kind: 'multipart', uploadId: uploadId(file.uploadId), ...metadata, version: fileVersion, sha256: file.sha256 };
    });
    if (new Set(files.map(file => file.platform)).size !== files.length) throw invalidInput();
    await Promise.all(files.map(async file => {
      if (file.kind === 'multipart') return;
      const pending = await service.from('invox_uploads').select('path,platform,file_name,size,version,created_by').eq('path', file.path).maybeSingle();
      if (pending.error) throw unavailable();
      const row = pending.data;
      if (!row || row.created_by !== admin.user_id || row.platform !== file.platform || row.file_name !== file.fileName || Number(row.size) !== file.size) throw fault('invalid_input', 'Um instalador não corresponde ao envio autorizado. Envie o arquivo novamente.');
      const stored = await service.storage.from(BUCKET).info(file.path);
      if (stored.error || !stored.data || Number(stored.data.size) !== file.size) throw fault('invalid_input', 'Um instalador não terminou de ser enviado ou possui tamanho diferente. Envie o arquivo novamente.');
    }));
    await multipartRpc('invox_publish_release', { p_version: version, p_release_notes: body.releaseNotes.trim(), p_files: files, p_admin_id: admin.user_id }, true);
    invalidatePublic();
    return adminState(admin);
  }

  return async function handleRequest(request) {
    const origin = request.headers.get('origin') || '';
    const headers = responseHeaders(origin);
    function json(value, status = 200) { return new Response(JSON.stringify(value), { status, headers }); }
    let counted = false;
    try {
      if (!allowedOrigin(origin)) throw fault('forbidden', 'Origem não permitida.', 403);
      if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers });
      if (request.method !== 'POST') { headers.set('Allow', 'POST, OPTIONS'); throw fault('invalid_method', 'Método não permitido.', 405); }
      if (activeRequests >= MAX_ACTIVE_REQUESTS) throw Object.assign(fault('rate_limited', 'Serviço ocupado. Tente novamente em instantes.', 429), { retryAfter: 1 });
      activeRequests++; counted = true;
      const body = await readBody(request, bodyTimeoutMs);
      switch (body.action) {
        case 'state': await rateLimit(request, 'public_state', 60, 120); return json(await cachedPublic('state', publicState));
        case 'game-state': await rateLimit(request, 'game_state', 60, 120); return json(await gameStateForInstallation(body));
        case 'player-bootstrap': return json(await playerBootstrap(request, body));
        case 'player-birthday-state':
        case 'player-birthday-set': return json(await playerBirthday(request, body));
        case 'player-cosmetics': return json(await playerCosmetics(request, body));
        case 'player-store-state':
        case 'player-wishlist-set':
        case 'player-store-purchase':
        case 'player-daily-claim':
        case 'player-redeem-code': return json(await playerStore(request, body));
        case 'player-heartbeat': await playerHeartbeat(request, body); return new Response(null, { status: 204, headers });
        case 'track-view': return json(await trackView(request, body));
        case 'login': return json(await login(request, body));
        case 'download': return json(await download(request, body));
        case 'download-part': return json(await downloadPart(request, body));
        case 'logout-download': return json(await logoutDownload(request, body));
        case 'feedback': return json(await feedback(request, body), 201);
        case 'game-feedback-with-contact': return json(await feedback(request, body, true), 201);
      }
      if (![...BIRTHDAY_ADMIN_ACTIONS, 'admin-state', 'admin-players-list', 'admin-player-set-banned', 'admin-cosmetics-list', 'admin-player-cosmetics', 'admin-player-cosmetic-set', 'admin-cosmetic-update', 'admin-reward-codes-list', 'admin-reward-code-save', 'admin-reward-code-redemptions', 'admin-commerce-state', 'admin-commerce-price-set', 'admin-commerce-offer-save', 'admin-commerce-daily-set', 'analytics', 'reset-analytics', 'save-access', 'create-download-code', 'create-download-codes', 'download-code-pool', 'select-copy-download-codes', 'revoke-download-code', 'update-feedback', 'create-upload', 'save-release', 'update-installer-version', 'prepare-installer-replacement', 'create-multipart-upload', 'multipart-part-upload', 'confirm-multipart-part', 'finish-multipart-upload', 'preview-multipart-upload', 'cleanup-multipart-upload', 'save-announcement', 'set-announcement-active'].includes(body.action)) throw invalidInput();
      const admin = await authenticate(request);
      if (!['admin-state', 'admin-players-list', 'admin-cosmetics-list', 'admin-player-cosmetics', 'admin-reward-codes-list', 'admin-reward-code-redemptions', 'admin-commerce-state', 'admin-birthday-settings', 'admin-player-birthday', 'analytics'].includes(body.action)) await rateLimit(request, 'admin_write', 60, 60, admin.user_id);
      switch (body.action) {
        case 'admin-birthday-settings':
        case 'admin-birthday-settings-set':
        case 'admin-player-birthday':
        case 'admin-player-birthday-set': return json(await adminBirthday(body, admin));
        case 'admin-state': return json(await adminState(admin));
        case 'admin-players-list': return json(await listPlayers(body, admin));
        case 'admin-player-set-banned': return json(await setPlayerBan(body, admin));
        case 'admin-cosmetics-list': return json(await adminCosmeticsList(body, admin));
        case 'admin-player-cosmetics': return json(await adminPlayerCosmetics(body, admin));
        case 'admin-player-cosmetic-set': return json(await setPlayerCosmetic(body, admin));
        case 'admin-cosmetic-update': return json(await updateCosmetic(body, admin));
        case 'admin-reward-codes-list': return json(await adminRewardCodesList(body, admin));
        case 'admin-reward-code-save': return json(await adminRewardCodeSave(body, admin));
        case 'admin-reward-code-redemptions': return json(await adminRewardCodeRedemptions(body, admin));
        case 'admin-commerce-state':
        case 'admin-commerce-price-set':
        case 'admin-commerce-offer-save':
        case 'admin-commerce-daily-set': return json(await adminCommerce(body, admin));
        case 'analytics': return json(await analytics(body));
        case 'reset-analytics': return json(await resetAnalytics(admin));
        case 'save-access': return json(await saveAccess(body));
        case 'create-download-code': return json(await createDownloadCode(body, admin));
        case 'create-download-codes': return json(await createDownloadCodes(body, admin));
        case 'download-code-pool': return json(await downloadCodePool(admin));
        case 'select-copy-download-codes': return json(await selectCopyDownloadCodes(body, admin));
        case 'revoke-download-code': return json(await accessRpc('invox_revoke_download_code', { p_admin_id: admin.user_id, p_id: uploadId(body.id) }));
        case 'update-feedback': return json(await updateFeedback(body));
        case 'save-announcement': return json(await saveAnnouncement(request, body, admin), 201);
        case 'set-announcement-active': return json(await setAnnouncementActive(body));
        case 'create-upload': return json(await createUpload(body, admin));
        case 'create-multipart-upload': return json(await createMultipartUpload(body, admin));
        case 'multipart-part-upload': return json(await multipartPartUpload(body, admin));
        case 'confirm-multipart-part': return json(await confirmMultipartPart(body, admin));
        case 'finish-multipart-upload': return json(await multipartRpc('invox_finish_multipart_upload', { p_admin_id: admin.user_id, p_upload_id: uploadId(body.uploadId) }));
        case 'preview-multipart-upload': return json(await mintMultipartDownload(uploadId(body.uploadId), await getSettings(), admin));
        case 'cleanup-multipart-upload': return json(await cleanupMultipartUpload(body, admin));
        case 'prepare-installer-replacement': return json(await prepareInstallerReplacement(body, admin));
        case 'save-release': return json(await saveRelease(body, admin));
        case 'update-installer-version': return json(await updateInstallerVersion(body, admin));
      }
      throw invalidInput();
    } catch (error) {
      // Nunca devolve erros de SQL, credenciais, tokens ou hashes ao navegador.
      const known = SAFE_FAULTS.has(error);
      if (known && error.retryAfter) headers.set('Retry-After', String(error.retryAfter));
      return json({ error: { code: known ? error.code : 'offline', message: known ? error.message : 'Serviço temporariamente indisponível. Tente novamente.' } }, known ? error.status : 503);
    } finally {
      if (counted) activeRequests--;
    }
  };
}

if (typeof Deno !== 'undefined') {
  const url = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const uploadLimitBytes = Number(Deno.env.get('INVOX_UPLOAD_LIMIT_BYTES') || DEFAULT_UPLOAD_LIMIT);
  const storageBudgetBytes = Number(Deno.env.get('INVOX_STORAGE_BUDGET_BYTES') || DEFAULT_STORAGE_BUDGET);
  const options = { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }, global: { fetch: createBoundedFetch() } };
  if (!url || !serviceKey || !anonKey) {
    Deno.serve(createUnavailableHandler());
  } else {
    const service = createClient(url, serviceKey, options);
    Deno.serve(createHandler({ service, rateSecret: serviceKey, accessCodeSecret: Deno.env.get('INVOX_ACCESS_CODE_SECRET') || serviceKey, storageOrigin: new URL(url).origin, publicCacheTtlMs: 2000, uploadLimitBytes, storageBudgetBytes, epicClientIds: Deno.env.get('INVOX_EPIC_CLIENT_IDS'), createAuthClient: () => createClient(url, anonKey, options) }));
  }
}
