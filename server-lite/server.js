#!/usr/bin/env node
// ЧАРО Лайт-сервер v1.0 — сервер мессенджера без зависимостей и без БД.
// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
//
// Что это: полный сервер ЧАРО в одном файле, говорящий ровно на языке
// официального клиента (Flutter/Android/Windows/Linux/Web):
//   • REST API  /api/v1/*   (auth, chats, messages, contacts, users, calls, sync, settings, media)
//   • WebSocket /ws?token=… (message.send, typing, read, presence, call.*, ping)
//   • Long-poll GET /api/v1/sync/poll — анти-блокировочный REST-fallback
//   • WebRTC-сигналинг звонков и P2P-файлов (offer/answer/ice ретрансляция)
//   • OTP-вход: код не отправляется по SMS, а показывается в консоли сервера
//     и в ответе API (режим «своего сервера»)
//
// Хранение: JSON-файл data/charo.json (перезапуск — данные на месте).
// Запуск: node server.js   (порт из PORT, по умолчанию 3000)
//
// Ноль npm-зависимостей: только встроенные модули Node.js.

'use strict';

const http = require('http');
const https = require('https');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

// ─── Конфигурация ──────────────────────────────────────────────────
const PORT = parseInt(process.env.PORT || '3000', 10);
const DATA_DIR = process.env.CHARO_DATA_DIR || path.join(__dirname, 'data');
const MEDIA_DIR = process.env.CHARO_MEDIA_DIR || path.join(DATA_DIR, 'media');
const DB_FILE = path.join(DATA_DIR, 'charo.json');
const WWW_DIR = path.join(__dirname, 'www');
const JWT_SECRET = process.env.CHARO_JWT_SECRET || crypto.randomBytes(32).toString('hex');
const ACCESS_TTL_MS = 15 * 60 * 1000;          // 15 минут
const REFRESH_TTL_MS = 30 * 24 * 60 * 60 * 1000; // 30 дней
const OTP_TTL_MS = 5 * 60 * 1000;              // 5 минут

// ─── Утилиты ───────────────────────────────────────────────────────
const now = () => new Date().toISOString();
const uid = (p) => `${p}_${crypto.randomBytes(12).toString('hex')}`;
const hashPassword = (pw) => crypto.createHash('sha256').update(String(pw)).digest('hex');
const sign = (obj) => crypto.createHmac('sha256', JWT_SECRET).update(JSON.stringify(obj)).digest('base64url');
const b64u = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
const b64uJson = (s) => JSON.parse(Buffer.from(s, 'base64url').toString('utf8'));

function makeToken(userId, ttlMs) {
  const payload = { userId, exp: Date.now() + ttlMs };
  return `${b64u({ alg: 'HS256', typ: 'JWT' })}.${b64u(payload)}.${sign(payload)}`;
}
function verifyToken(token) {
  try {
    const [h, p, s] = String(token || '').split('.');
    if (!h || !p || !s) return null;
    const header = b64uJson(h);
    if (!header || header.alg !== 'HS256') return null;
    if (sign(b64uJson(p)) !== s) return null;
    const payload = b64uJson(p);
    if (!payload.userId || payload.exp < Date.now()) return null;
    return payload;
  } catch { return null; }
}
function normalizePhone(raw) {
  const d = String(raw || '').replace(/\D/g, '');
  return d ? `+${d}` : '';
}
function json(res, code, body) {
  const buf = Buffer.from(JSON.stringify(body));
  res.writeHead(code, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': buf.length,
    'Access-Control-Allow-Origin': '*',
  });
  res.end(buf);
}
const ok = (res, body) => json(res, 200, body ?? {});
const created = (res, body) => json(res, 201, body ?? {});
const noContent = (res) => { res.writeHead(204, { 'Access-Control-Allow-Origin': '*' }); res.end(); };
const bad = (res, msg, code = 400) => json(res, code, { message: msg });
const unauthorized = (res) => bad(res, 'Не авторизован', 401);
const notFound = (res) => bad(res, 'Не найдено', 404);
const publicUser = (u) => u ? ({
  id: u.id, username: u.username, display_name: u.displayName,
  displayName: u.displayName, avatar_url: u.avatarUrl, avatarUrl: u.avatarUrl,
  phone: u.phone, nostrNpub: u.nostrNpub, is_online: u.isOnline, isOnline: u.isOnline,
  last_seen: u.lastSeen, lastSeen: u.lastSeen, status: 'ACTIVE',
}) : null;

// ─── JSON-хранилище ────────────────────────────────────────────────
let db = {
  users: [],      // {id, username, displayName, phone, email, passwordHash, avatarUrl, nostrNpub, bio, isOnline, lastSeen, createdAt}
  otps: [],       // {identifier, code, expiresAt}
  tokens: [],     // {refreshToken, userId, expiresAt}
  contacts: [],   // {userId, contactUserId}
  chats: [],      // {id, type: 'PRIVATE'|'GROUP', title, avatarUrl, createdAt, updatedAt}
  members: [],    // {chatId, userId, role, lastReadAt, isMuted, isPinned, isArchived}
  messages: [],   // {id, chatId, senderId, type, content, replyToId, isEdited, isDeleted, createdAt}
  reactions: [],  // {messageId, userId, emoji}
  calls: [],      // {id, chatId, callerId, type, status, startedAt, endedAt, durationSec, members:[userIds]}
  media: [],      // {id, ownerId, type, url, thumbnailUrl, mimeType, sizeBytes, filename}
  events: {},     // userId -> [{id, type, data, timestamp}]  (long-poll стрим)
  counters: {},   // секвенсоры ID
};

function loadDb() {
  try {
    if (fs.existsSync(DB_FILE)) {
      const raw = JSON.parse(fs.readFileSync(DB_FILE, 'utf8'));
      db = { ...db, ...raw };
      if (!db.events) db.events = {};
      console.log(`[charo] база загружена: ${db.users.length} пользователей, ${db.chats.length} чатов, ${db.messages.length} сообщений`);
    }
  } catch (e) {
    console.error('[charo] не удалось прочитать базу, начинаю с пустой:', e.message);
  }
}
let saveTimer = null;
function saveDb() {
  // Дебаунс записи: не чаще раза в 500 мс
  if (saveTimer) return;
  saveTimer = setTimeout(() => {
    saveTimer = null;
    try {
      fs.mkdirSync(DATA_DIR, { recursive: true });
      fs.writeFileSync(DB_FILE + '.tmp', JSON.stringify(db));
      fs.renameSync(DB_FILE + '.tmp', DB_FILE);
    } catch (e) {
      console.error('[charo] ошибка записи базы:', e.message);
    }
  }, 500);
}

// ─── Персистентность через GitHub (бесплатная замена диска) ────────
// Free-план Render стирает файловую систему при каждом деплое/засыпании.
// Решение: держать снапшот базы в ветке `data` репозитория.
//   CHARO_GITHUB_REPO  — например "ваш-логин/charo-server"
//   CHARO_GITHUB_TOKEN — fine-grained PAT с Contents: read/write
// При старте сервер тянет data/charo.json из ветки, при изменениях —
// пушит (не чаще раза в минуту). Медиа-файлы в снапшот не входят
// (лимит 100 МБ на файл GitHub): на free их лучше не копить.
const GH_REPO = process.env.CHARO_GITHUB_REPO || '';
const GH_TOKEN = process.env.CHARO_GITHUB_TOKEN || '';
const GH_BRANCH = 'data';
const GH_ENABLED = !!(GH_REPO && GH_TOKEN);

function ghRequest(method, apiPath, body) {
  return new Promise((resolve, reject) => {
    const payload = body ? JSON.stringify(body) : null;
    const req = https.request({
      hostname: 'api.github.com',
      path: apiPath,
      method,
      headers: {
        'User-Agent': 'charo-server-lite',
        'Authorization': `Bearer ${GH_TOKEN}`,
        'Accept': 'application/vnd.github+json',
        ...(payload ? { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(payload) } : {}),
      },
      timeout: 15000,
    }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        const raw = Buffer.concat(chunks).toString('utf8');
        let json = null;
        try { json = raw ? JSON.parse(raw) : null; } catch {}
        resolve({ status: res.statusCode, json });
      });
    });
    req.on('error', reject);
    req.on('timeout', () => req.destroy(new Error('github timeout')));
    if (payload) req.write(payload);
    req.end();
  });
}

// Тянем актуальный снапшот из ветки data (если локальный файл свежее — не трогаем)
async function ghRestoreDb() {
  if (!GH_ENABLED) return;
  try {
    // Локальная база есть и она не пуста? Сравним время с коммитом.
    const localRaw = fs.existsSync(DB_FILE) ? fs.readFileSync(DB_FILE, 'utf8') : null;
    const localDb = localRaw ? JSON.parse(localRaw) : null;
    const localCount = localDb ? (localDb.users?.length || 0) + (localDb.messages?.length || 0) : 0;

    const res = await ghRequest('GET', `/repos/${GH_REPO}/contents/data%2Fcharo.json?ref=${GH_BRANCH}`);
    if (res.status !== 200 || !res.json || !res.json.content) {
      console.log(`[charo/github] снапшота в ветке ${GH_BRANCH} нет (${res.status}) — начинаем ${localCount ? 'с локального' : 'с пустого'}`);
      return;
    }
    const remote = JSON.parse(Buffer.from(res.json.content, 'base64').toString('utf8'));
    const remoteCount = (remote.users?.length || 0) + (remote.messages?.length || 0);
    if (remoteCount > localCount) {
      db = { ...db, ...remote };
      if (!db.events) db.events = {};
      fs.mkdirSync(DATA_DIR, { recursive: true });
      fs.writeFileSync(DB_FILE, JSON.stringify(db));
      console.log(`[charo/github] база восстановлена из ветки ${GH_BRANCH}: ${remote.users.length} пользователей, ${remote.messages.length} сообщений`);
    } else {
      console.log(`[charo/github] локальная база актуальнее (${localCount} ≥ ${remoteCount}) — не трогаем`);
    }
  } catch (e) {
    console.error('[charo/github] restore не удался:', e.message);
  }
}

// Пушим снапшот в ветку data (создаём ветку от main, если её нет)
let ghPushing = false;
let ghLastPushAt = 0;
async function ghSnapshotDb() {
  if (!GH_ENABLED || ghPushing) return;
  ghPushing = true;
  try {
    const content = Buffer.from(JSON.stringify(db)).toString('base64');
    // Текущий файл в ветке (нужен sha для обновления)
    const cur = await ghRequest('GET', `/repos/${GH_REPO}/contents/data%2Fcharo.json?ref=${GH_BRANCH}`);
    let sha = null, branchExists = true;
    if (cur.status === 404) {
      // Ветки нет: создаём пустой коммит-ветку от default branch
      const repoInfo = await ghRequest('GET', `/repos/${GH_REPO}`);
      if (repoInfo.status !== 200) throw new Error(`repo info ${repoInfo.status}`);
      const defBranch = repoInfo.json.default_branch || 'main';
      const refRes = await ghRequest('GET', `/repos/${GH_REPO}/git/ref/heads%2F${defBranch}`);
      if (refRes.status !== 200) throw new Error(`ref ${refRes.status}`);
      const headSha = refRes.json.object.sha;
      // tree в create-commit требует SHA tree-объекта, а не коммита
      const commitInfo = await ghRequest('GET', `/repos/${GH_REPO}/git/commits/${headSha}`);
      if (commitInfo.status !== 200) throw new Error(`commit info ${commitInfo.status}`);
      const newCommit = await ghRequest('POST', `/repos/${GH_REPO}/git/commits`, {
        message: 'charo: init data branch',
        tree: commitInfo.json.tree.sha,
        parents: [headSha],
      });
      if (newCommit.status !== 201) throw new Error(`create commit ${newCommit.status}`);
      const branchRes = await ghRequest('POST', `/repos/${GH_REPO}/git/refs`, {
        ref: `refs/heads/${GH_BRANCH}`,
        sha: newCommit.json.sha,
      });
      if (branchRes.status !== 201 && branchRes.status !== 422) throw new Error(`create branch ${branchRes.status}`);
      branchExists = branchRes.status === 201;
    } else if (cur.status === 200 && cur.json) {
      sha = cur.json.sha;
    } else if (cur.status !== 200) {
      throw new Error(`get file ${cur.status}`);
    }
    const upd = await ghRequest('PUT', `/repos/${GH_REPO}/contents/data%2Fcharo.json`, {
      message: `charo: snapshot ${new Date().toISOString()}`,
      content,
      branch: GH_BRANCH,
      ...(sha ? { sha } : {}),
    });
    if (upd.status === 200 || upd.status === 201) {
      ghLastPushAt = Date.now();
      console.log(`[charo/github] снапшот сохранён (${Math.round(content.length * 3 / 4 / 1024)} КБ)`);
    } else {
      throw new Error(`put file ${upd.status}: ${upd.json?.message || ''}`);
    }
  } catch (e) {
    console.error('[charo/github] snapshot не удался:', e.message);
  } finally {
    ghPushing = false;
  }
}
// Регулярный снапшот: каждые 3 минуты, если были изменения
let ghDirty = false;
const _origSaveDb = saveDb;
saveDb = function () {
  ghDirty = true;
  _origSaveDb();
};
setInterval(() => {
  if (GH_ENABLED && ghDirty && Date.now() - ghLastPushAt > 60_000) {
    ghDirty = false;
    ghSnapshotDb();
  }
}, 180_000).unref();


function nextSeq(name) {
  db.counters[name] = (db.counters[name] || 0) + 1;
  return db.counters[name];
}
function eventCursor(ev) { return ev ? String(ev._seq || 0) + '-0' : '0-0'; }

// ─── События: WS-online рассылка + long-poll стрим ─────────────────
const sockets = new Map();     // userId -> Set<WebSocket>
function pushEvent(userId, type, data) {
  const ev = { _seq: nextSeq('ev'), type, data, timestamp: Date.now() };
  const list = db.events[userId] = db.events[userId] || [];
  list.push(ev);
  // Ограничиваем историю событий (хватит с головой для long-poll)
  if (list.length > 2000) db.events[userId] = list.slice(-1000);
  // WS-рассылка подключённым
  const set = sockets.get(userId);
  if (set) for (const ws of set) {
    if (ws.readyState === 1) ws.send(JSON.stringify({ type, data, timestamp: ev.timestamp }));
  }
  saveDb();
  return ev;
}
function broadcastToChat(chatId, type, data, exceptUserId) {
  for (const m of db.members.filter(m => m.chatId === chatId)) {
    if (exceptUserId && m.userId === exceptUserId) continue;
    pushEvent(m.userId, type, data);
  }
}

// ─── Доменная логика ───────────────────────────────────────────────
function findPrivateChat(a, b) {
  return db.chats.find(c => {
    if (c.type !== 'PRIVATE') return false;
    const ids = db.members.filter(m => m.chatId === c.id).map(m => m.userId);
    return ids.length === 2 && ids.includes(a) && ids.includes(b);
  });
}
function ensurePrivateChat(a, b) {
  let chat = findPrivateChat(a, b);
  if (!chat) {
    chat = { id: uid('chat'), type: 'PRIVATE', title: null, avatarUrl: null, createdAt: now(), updatedAt: now() };
    db.chats.push(chat);
    db.members.push({ chatId: chat.id, userId: a, role: 'MEMBER', lastReadAt: null, isMuted: false, isPinned: false, isArchived: false });
    db.members.push({ chatId: chat.id, userId: b, role: 'MEMBER', lastReadAt: null, isMuted: false, isPinned: false, isArchived: false });
    saveDb();
  }
  return chat;
}
function chatMembers(chatId) { return db.members.filter(m => m.chatId === chatId); }
function isMember(chatId, userId) { return db.members.some(m => m.chatId === chatId && m.userId === userId); }
function chatTitleFor(chat, userId) {
  if (chat.type !== 'PRIVATE') return chat.title || 'Группа';
  const other = chatMembers(chat.id).find(m => m.userId !== userId);
  const u = other && db.users.find(u => u.id === other.userId);
  return (u && (u.displayName || u.username)) || 'Чат';
}
function messageJson(m, forUserId) {
  const sender = db.users.find(u => u.id === m.senderId);
  const content = typeof m.content === 'string' ? m.content : m.content;
  return {
    id: m.id,
    chat_id: m.chatId, chatId: m.chatId,
    sender_id: m.senderId, senderId: m.senderId,
    sender: sender ? { id: sender.id, username: sender.username, display_name: sender.displayName, displayName: sender.displayName, avatar_url: sender.avatarUrl, avatarUrl: sender.avatarUrl } : null,
    is_me: forUserId ? m.senderId === forUserId : false,
    type: m.type,
    content,
    is_edited: m.isEdited, isEdited: m.isEdited,
    is_deleted: m.isDeleted, isDeleted: m.isDeleted,
    created_at: m.createdAt, createdAt: m.createdAt,
    read_at: m.readAt || null,
    status: 'sent',
    reactions: db.reactions.filter(r => r.messageId === m.id).map(r => ({ emoji: r.emoji, userId: r.userId, count: 1 })),
  };
}
function chatListJson(membership, userId) {
  const chat = db.chats.find(c => c.id === membership.chatId);
  if (!chat) return null;
  const msgs = db.messages.filter(m => m.chatId === chat.id && !m.isDeleted);
  const last = msgs[msgs.length - 1];
  const unread = msgs.filter(m => m.senderId !== userId && (!membership.lastReadAt || m.createdAt > membership.lastReadAt)).length;
  let isOnline = false, lastSeen = null, memberCount = chatMembers(chat.id).length;
  if (chat.type === 'PRIVATE') {
    const other = chatMembers(chat.id).find(m => m.userId !== userId);
    const u = other && db.users.find(u => u.id === other.userId);
    if (u) { isOnline = !!u.isOnline; lastSeen = u.lastSeen || null; }
  }
  return {
    id: chat.id,
    type: chat.type === 'PRIVATE' ? 'private' : 'group',
    title: chatTitleFor(chat, userId),
    avatar_url: chat.type === 'PRIVATE'
      ? (db.users.find(u => u.id === (chatMembers(chat.id).find(m => m.userId !== userId) || {}).userId) || {}).avatarUrl || null
      : chat.avatarUrl,
    last_message: last ? (typeof last.content === 'object' && last.content ? (last.content.text ?? JSON.stringify(last.content)) : String(last.content ?? '')) : null,
    last_message_sender: last ? last.senderId : null,
    last_message_at: last ? last.createdAt : null,
    unread_count: unread,
    is_muted: membership.isMuted,
    is_pinned: membership.isPinned,
    is_archived: membership.isArchived,
    member_count: memberCount,
    is_online: isOnline,
    last_seen: lastSeen,
  };
}
function handleAuth(req, res, body) {
  // POST /api/v1/auth/verify — обменять OTP на токены (проверяем ПЕРВЫМ:
  // у verify тоже есть identifier, иначе ветка логина перехватит его)
  if (req.method === 'POST' && body.identifier !== undefined && body.code !== undefined) {
    const entry = db.otps.find(o => o.identifier === body.identifier && o.code === body.code);
    if (!entry || entry.expiresAt < Date.now()) return bad(res, 'Неверный или просроченный код', 401);
    db.otps = db.otps.filter(o => o !== entry);
    const user = db.users.find(u => u.phone === normalizePhone(body.identifier) || u.email === body.identifier);
    if (!user) return bad(res, 'Пользователь не найден', 404);
    const accessToken = makeToken(user.id, ACCESS_TTL_MS);
    const refreshToken = makeToken(user.id, REFRESH_TTL_MS);
    db.tokens.push({ refreshToken, userId: user.id, expiresAt: Date.now() + REFRESH_TTL_MS });
    saveDb();
    return ok(res, {
      access_token: accessToken, refresh_token: refreshToken,
      user: publicUser(user),
    });
  }
  // POST /api/v1/auth/login — выдать OTP
  if (req.method === 'POST' && body.identifier !== undefined) {
    const user = db.users.find(u => u.phone === normalizePhone(body.identifier) || u.email === body.identifier);
    // Не раскрываем, существует ли пользователь (защита от перебора)
    const generic = { message: 'Код отправлен. В режиме своего сервера код ниже и в логах сервера.', expires_in: 300 };
    if (!user) return ok(res, generic);
    const code = String(Math.floor(100000 + Math.random() * 900000));
    db.otps = db.otps.filter(o => o.identifier !== body.identifier);
    db.otps.push({ identifier: body.identifier, code, expiresAt: Date.now() + OTP_TTL_MS });
    saveDb();
    console.log(`[charo] OTP для ${body.identifier}: ${code}`);
    return ok(res, { ...generic, code });
  }
  return bad(res, 'Неверный запрос');
}

// ─── WebSocket (ручная реализация поверх http.Server) ──────────────
const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const wsClients = new Set();
function acceptWebSocket(req, socket) {
  const key = req.headers['sec-websocket-key'];
  if (!key) { socket.destroy(); return null; }
  const accept = crypto.createHash('sha1').update(key + WS_GUID).digest('base64');
  socket.write(
    'HTTP/1.1 101 Switching Protocols\r\n' +
    'Upgrade: websocket\r\n' +
    'Connection: Upgrade\r\n' +
    `Sec-WebSocket-Accept: ${accept}\r\n\r\n`
  );
  socket.setNoDelay(true);

  // Простая обёртка WebSocket (текстовые фреймы, клиентские маски)
  const ws = {
    socket, readyState: 1, userId: null,
    send: (text) => { try { socket.write(encodeWsFrame(Buffer.from(text, 'utf8'), 0x1)); } catch {} },
    close: () => { try { socket.write(encodeWsFrame(Buffer.alloc(0), 0x8)); } catch {} ; socket.destroy(); },
  };
  wsClients.add(ws);
  let buf = Buffer.alloc(0);
  let pingTimer = setInterval(() => { if (ws.readyState === 1) try { socket.write(encodeWsFrame(Buffer.alloc(0), 0x9)); } catch {} }, 30000);

  socket.on('data', (chunk) => {
    buf = Buffer.concat([buf, chunk]);
    while (true) {
      const frame = tryDecodeWsFrame(buf);
      if (!frame) break;
      buf = buf.subarray(frame.frameLength);
      if (frame.opcode === 0x8) { cleanup(); socket.destroy(); return; }
      if (frame.opcode === 0x9) { try { socket.write(encodeWsFrame(frame.payload, 0xA)); } catch {} continue; }
      if (frame.opcode === 0x1) {
        let msg = null;
        try { msg = JSON.parse(frame.payload.toString('utf8')); } catch {}
        if (msg) handleWsMessage(ws, msg);
      }
    }
  });
  socket.on('close', cleanup);
  socket.on('error', cleanup);
  function cleanup() {
    clearInterval(pingTimer);
    ws.readyState = 3;
    wsClients.delete(ws);
    if (ws.userId) {
      const set = sockets.get(ws.userId);
      if (set) { set.delete(ws); if (!set.size) sockets.delete(ws.userId); }
      const stillOnline = set && set.size > 0;
      const u = db.users.find(u => u.id === ws.userId);
      if (u && !stillOnline) {
        u.isOnline = false; u.lastSeen = now(); saveDb();
        for (const c of db.contacts.filter(c => c.userId === ws.userId || c.contactUserId === ws.userId)) {
          const other = c.userId === ws.userId ? c.contactUserId : c.userId;
          pushEvent(other, 'presence', { userId: ws.userId, is_online: false, last_seen: u.lastSeen });
        }
      }
    }
  }
  return ws;
}
function encodeWsFrame(payload, opcode) {
  const len = payload.length;
  let header;
  if (len < 126) { header = Buffer.alloc(2); header[1] = len; }
  else if (len < 65536) { header = Buffer.alloc(4); header[1] = 126; header.writeUInt16BE(len, 2); }
  else { header = Buffer.alloc(10); header[1] = 127; header.writeBigUInt64BE(BigInt(len), 2); }
  header[0] = 0x80 | opcode;
  return Buffer.concat([header, payload]);
}
function tryDecodeWsFrame(buf) {
  if (buf.length < 2) return null;
  const opcode = buf[0] & 0x0f;
  const masked = (buf[1] & 0x80) !== 0;
  let len = buf[1] & 0x7f, off = 2;
  if (len === 126) { if (buf.length < 4) return null; len = buf.readUInt16BE(2); off = 4; }
  else if (len === 127) { if (buf.length < 10) return null; len = Number(buf.readBigUInt64BE(2)); off = 10; }
  const mask = masked ? buf.subarray(off, off + 4) : null;
  if (masked) off += 4;
  if (buf.length < off + len) return null;
  let payload = buf.subarray(off, off + len);
  if (mask) { const out = Buffer.alloc(len); for (let i = 0; i < len; i++) out[i] = payload[i] ^ mask[i % 4]; payload = out; }
  return { opcode, payload, frameLength: off + len };
}

// ─── Обработка WS-сообщений ────────────────────────────────────────
function handleWsMessage(ws, msg) {
  const type = msg.type;
  const data = msg.data || {};
  switch (type) {
    case 'ping': ws.send(JSON.stringify({ type: 'pong', data: {} })); return;
    case 'auth': {
      // Подключение уже авторизовано через ?token=, это дубль
      if (ws.userId) return;
      const payload = verifyToken(data.token);
      if (payload) attachUser(ws, payload.userId);
      return;
    }
  }
  if (!ws.userId) return; // всё остальное — только авторизованным

  switch (type) {
    case 'message.send': {
      const { chatId, content, type: msgType, replyTo, tempId } = data;
      if (!chatId || !isMember(chatId, ws.userId)) return;
      const m = {
        id: uid('msg'), chatId, senderId: ws.userId,
        type: msgType || 'text',
        content: content, replyToId: replyTo || null,
        isEdited: false, isDeleted: false, createdAt: now(),
      };
      db.messages.push(m);
      const chat = db.chats.find(c => c.id === chatId);
      if (chat) chat.updatedAt = now();
      saveDb();
      const payload = messageJson(m, null);
      broadcastToChat(chatId, 'message.new', { ...payload, tempId });
      pushEvent(ws.userId, 'message.status', { messageId: m.id, tempId, status: 'sent' });
      return;
    }
    case 'message.update': {
      const m = db.messages.find(x => x.id === data.messageId);
      if (!m || m.senderId !== ws.userId) return;
      m.content = data.content; m.isEdited = true; saveDb();
      broadcastToChat(m.chatId, 'message.updated', messageJson(m, null));
      return;
    }
    case 'message.delete': {
      const m = db.messages.find(x => x.id === data.messageId);
      if (!m || (m.senderId !== ws.userId)) return;
      m.isDeleted = true; m.content = null; saveDb();
      broadcastToChat(m.chatId, 'message.deleted', { id: m.id, chat_id: m.chatId });
      return;
    }
    case 'typing.start': broadcastToChat(data.chatId, 'typing', { chatId: data.chatId, userId: ws.userId }, ws.userId); return;
    case 'typing.stop': broadcastToChat(data.chatId, 'typing.stop', { chatId: data.chatId, userId: ws.userId }, ws.userId); return;
    case 'read': {
      const membership = db.members.find(m => m.chatId === data.chatId && m.userId === ws.userId);
      if (membership) { membership.lastReadAt = now(); saveDb(); }
      const last = db.messages.find(x => x.id === data.lastMessageId);
      if (last) pushEvent(last.senderId, 'message.status', { messageId: last.id, status: 'read', chatId: data.chatId });
      return;
    }
    case 'presence': {
      const u = db.users.find(u => u.id === ws.userId);
      if (u) {
        u.isOnline = data.status !== 'offline';
        if (!u.isOnline) u.lastSeen = now();
        saveDb();
        // Рассказываем контактам
        for (const c of db.contacts.filter(c => c.userId === ws.userId || c.contactUserId === ws.userId)) {
          const other = c.userId === ws.userId ? c.contactUserId : c.userId;
          pushEvent(other, 'presence', { userId: ws.userId, is_online: u.isOnline, last_seen: u.lastSeen });
        }
      }
      return;
    }
    case 'call.initiate': {
      const targetId = data.targetUserId;
      const target = db.users.find(u => u.id === targetId);
      if (!target) return;
      const caller = db.users.find(u => u.id === ws.userId);
      const call = {
        id: uid('call'), chatId: data.chatId || null, callerId: ws.userId,
        type: data.type || 'voice', status: 'RINGING',
        startedAt: now(), endedAt: null, durationSec: null,
        members: [ws.userId, targetId],
      };
      db.calls.push(call); saveDb();
      pushEvent(targetId, 'call.incoming', {
        callId: call.id, callerId: ws.userId,
        callerName: (caller && (caller.displayName || caller.username)) || 'Неизвестный',
        callerAvatarUrl: caller ? caller.avatarUrl : null,
        type: call.type, chatId: call.chatId,
      });
      return;
    }
    case 'call.hangup': {
      const call = db.calls.find(c => c.id === data.callId);
      if (!call) return;
      call.status = data.reason === 'declined' ? 'DECLINED' : 'ENDED';
      call.endedAt = now();
      call.durationSec = call.startedAt ? Math.round((Date.now() - Date.parse(call.startedAt)) / 1000) : null;
      saveDb();
      for (const pid of call.members) if (pid !== ws.userId) {
        pushEvent(pid, 'call.hangup', { callId: call.id, reason: data.reason || 'ended', endedBy: ws.userId });
      }
      return;
    }
    case 'call.offer': case 'call.answer': case 'call.ice': case 'call.reject': {
      // Ретрансляция WebRTC-сигналов адресату звонка
      const call = db.calls.find(c => c.id === data.callId);
      if (!call) return;
      for (const pid of call.members) if (pid !== ws.userId) {
        pushEvent(pid, type, { callId: data.callId, data: data.data, from: ws.userId });
      }
      return;
    }
    case 'p2p.signal': {
      // P2P-передача файлов: сигналы адресуются конкретному пользователю
      const targetId = data.targetUserId;
      if (targetId) pushEvent(targetId, 'p2p.signal', { ...data, from: ws.userId });
      return;
    }
    case 'message.forward': {
      const m = db.messages.find(x => x.id === data.messageId);
      if (!m) return;
      const chat2 = db.chats.find(c => c.id === data.chatId);
      if (!chat2 || !isMember(chat2.id, ws.userId)) return;
      const copy = {
        id: uid('msg'), chatId: chat2.id, senderId: ws.userId, type: m.type,
        content: m.content, replyToId: null, isEdited: false, isDeleted: false, createdAt: now(),
      };
      db.messages.push(copy); chat2.updatedAt = now(); saveDb();
      broadcastToChat(chat2.id, 'message.new', messageJson(copy, null));
      return;
    }
  }
}
function attachUser(ws, userId) {
  ws.userId = userId;
  if (!sockets.has(userId)) sockets.set(userId, new Set());
  sockets.get(userId).add(ws);
  const u = db.users.find(u => u.id === userId);
  if (u) { u.isOnline = true; saveDb(); }
}

// ─── HTTP-роутер ───────────────────────────────────────────────────
function readBody(req) {
  return new Promise((resolve) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', () => resolve(Buffer.alloc(0)));
  });
}
function parseJsonBody(buf) {
  if (!buf.length) return {};
  try { return JSON.parse(buf.toString('utf8')); } catch { return {}; }
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
  const p = url.pathname;

  // CORS (веб-клиент и локальные приложения)
  if (req.method === 'OPTIONS') {
    res.writeHead(204, {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'GET,POST,PATCH,PUT,DELETE,OPTIONS',
      'Access-Control-Allow-Headers': 'Authorization,Content-Type,X-App-Version,X-Platform',
      'Access-Control-Max-Age': '86400',
    });
    return res.end();
  }

  // Статика веб-клиента: Flutter-сборка (assets/, canvaskit/, *.js) или
  // простой index.html. Раздаём любые файлы из www/, кроме /api, /ws и /media-files
  // (медиа хранятся вне www/ — их отдаёт sendMediaFile ниже).
  if (req.method === 'GET' && !p.startsWith('/api/') && p !== '/ws' && !p.startsWith('/ws?') && !p.startsWith('/media-files/')) {
    const rel = decodeURIComponent(p.split('?')[0]).replace(/^\/+/, '');
    const abs = rel ? path.join(WWW_DIR, rel) : path.join(WWW_DIR, 'index.html');
    // Защита от выхода за пределы www/ (path traversal)
    if (abs.startsWith(WWW_DIR)) {
      try {
        if (rel && !fs.existsSync(abs)) throw new Error('no file');
        // Каталог или корень → index.html (SPA-фолбэк)
        if (!rel || fs.statSync(abs).isDirectory()) {
          return sendFile(res, path.join(WWW_DIR, 'index.html'));
        }
        return sendFile(res, abs);
      } catch { /* файл нет — ниже 404 для не-корневых путей */ }
    }
    if (p === '/' || p === '/index.html') {
      return bad(res, 'Веб-клиент не собран (нет www/index.html)', 404);
    }
    return notFound(res);
  }
  if (req.method === 'GET' && p.startsWith('/media-files/')) {
    return sendMediaFile(res, p);
  }

  // WebSocket-апгрейд обрабатывается в событии upgrade сервера
  if (p === '/ws' || p.startsWith('/ws?')) {
    return bad(res, 'Ожидается WebSocket-подключение', 400);
  }

  if (!p.startsWith('/api/')) return notFound(res);
  const auth = requireAuth(req);
  // Тело читается РОВНО один раз: JSON для обычных маршрутов,
  // сырой буфер — для загрузки медиа (multipart)
  const rawBody = ['POST', 'PATCH', 'PUT', 'DELETE'].includes(req.method) ? await readBody(req) : Buffer.alloc(0);
  const body = parseJsonBody(rawBody);
  const q = url.searchParams;

  try {
    // ── Health ──
    if (p === '/api/v1/health') return ok(res, { status: 'ok', time: now(), version: 'charo-lite-1.0' });

    // ── Auth ──
    if (p === '/api/v1/auth/login' && req.method === 'POST') return handleAuth(req, res, body);
    if (p === '/api/v1/auth/verify' && req.method === 'POST') return handleAuth(req, res, body);
    if (p === '/api/v1/auth/register' && req.method === 'POST') {
      const username = String(body.username || '').trim();
      const phone = normalizePhone(body.phone);
      if (!/^[a-zA-Z0-9_]{3,64}$/.test(username)) return bad(res, 'Username: только латиница, цифры и _, 3-64 символа');
      if (db.users.some(u => u.username.toLowerCase() === username.toLowerCase())) return bad(res, 'Этот username уже занят', 409);
      if (phone && db.users.some(u => u.phone === phone)) return bad(res, 'Этот телефон уже зарегистрирован', 409);
      const user = {
        id: uid('user'), username,
        displayName: String(body.display_name || username),
        phone, email: body.email || null,
        passwordHash: body.password ? hashPassword(body.password) : null,
        avatarUrl: null, nostrNpub: null, bio: null,
        isOnline: false, lastSeen: null, createdAt: now(),
      };
      db.users.push(user); saveDb();
      console.log(`[charo] регистрация: @${username} (${user.id})`);
      return created(res, { id: user.id, username: user.username, message: 'Зарегистрировано. Теперь войдите по номеру и коду.' });
    }
    if (p === '/api/v1/auth/login/password' && req.method === 'POST') {
      const user = db.users.find(u => u.phone === normalizePhone(body.identifier) || u.email === body.identifier);
      if (!user || !user.passwordHash || user.passwordHash !== hashPassword(body.password)) return bad(res, 'Неверный логин или пароль', 401);
      const accessToken = makeToken(user.id, ACCESS_TTL_MS);
      const refreshToken = makeToken(user.id, REFRESH_TTL_MS);
      db.tokens.push({ refreshToken, userId: user.id, expiresAt: Date.now() + REFRESH_TTL_MS });
      saveDb();
      return ok(res, { access_token: accessToken, refresh_token: refreshToken, user: publicUser(user) });
    }
    if (p === '/api/v1/auth/refresh' && req.method === 'POST') {
      const payload = verifyToken(body.refresh_token);
      const row = db.tokens.find(t => t.refreshToken === body.refresh_token);
      if (!payload || !row || row.expiresAt < Date.now()) return bad(res, 'Невалидный refresh token', 401);
      const accessToken = makeToken(payload.userId, ACCESS_TTL_MS);
      const refreshToken = makeToken(payload.userId, REFRESH_TTL_MS);
      db.tokens = db.tokens.filter(t => t !== row);
      db.tokens.push({ refreshToken, userId: payload.userId, expiresAt: Date.now() + REFRESH_TTL_MS });
      saveDb();
      return ok(res, { access_token: accessToken, refresh_token: refreshToken });
    }
    if (p === '/api/v1/auth/logout' && req.method === 'POST') {
      if (auth) db.tokens = db.tokens.filter(t => t.userId !== auth.userId);
      saveDb();
      return ok(res, { ok: true });
    }
    if (p.startsWith('/api/v1/auth/')) return bad(res, 'Метод авторизации не поддерживается лайт-сервером', 400);

    if (!auth) return unauthorized(res);
    const me = db.users.find(u => u.id === auth.userId);
    if (!me) return unauthorized(res);

    // ── Users ──
    if (p === '/api/v1/users/me' && req.method === 'GET') return ok(res, publicUser(me));
    if (p === '/api/v1/users/me' && req.method === 'PATCH') {
      if (body.display_name !== undefined) me.displayName = body.display_name;
      if (body.displayName !== undefined) me.displayName = body.displayName;
      if (body.bio !== undefined) me.bio = body.bio;
      if (body.nostr_npub !== undefined) me.nostrNpub = body.nostr_npub;
      saveDb();
      return ok(res, publicUser(me));
    }
    if (p === '/api/v1/users/search' && req.method === 'GET') {
      const query = String(q.get('q') || '').trim().toLowerCase();
      if (!query || query.length < 2) return ok(res, { users: [], chats: [], messages: [], contacts: [] });
      const users = db.users
        .filter(u => u.id !== me.id && (
          u.username.toLowerCase().includes(query) ||
          (u.displayName || '').toLowerCase().includes(query) ||
          normalizePhone(u.phone).includes(query.replace(/\D/g, '') ? `+${query.replace(/\D/g, '')}` : '~~~none~~~')
        ))
        .slice(0, 20)
        .map(u => ({
          id: u.id, username: u.username, displayName: u.displayName,
          display_name: u.displayName, avatarUrl: u.avatarUrl, avatar_url: u.avatarUrl,
          isOnline: u.isOnline, is_online: u.isOnline, lastSeen: u.lastSeen, last_seen: u.lastSeen,
        }));
      const myContactIds = db.contacts.filter(c => c.userId === me.id).map(c => c.contactUserId);
      const contacts = db.users.filter(u => myContactIds.includes(u.id) && u.username.toLowerCase().includes(query))
        .map(u => ({ id: u.id, username: u.username, display_name: u.displayName, avatar_url: u.avatarUrl }));
      return ok(res, { users, contacts, chats: [], messages: [] });
    }
    if (p === '/api/v1/users/by-phone' && req.method === 'GET') {
      const digits = q.get('phone');
      const users = db.users.filter(u => normalizePhone(u.phone) === normalizePhone(digits))
        .map(u => ({ ...publicUser(u), phone: u.phone }));
      return ok(res, { users });
    }
    const userMatch = p.match(/^\/api\/v1\/users\/([^/]+)$/);
    if (userMatch && req.method === 'GET') {
      const u = db.users.find(x => x.id === userMatch[1] || x.username === userMatch[1]);
      if (!u) return notFound(res);
      return ok(res, publicUser(u));
    }

    // ── Contacts ──
    if (p === '/api/v1/contacts' && req.method === 'GET') {
      const myContacts = db.contacts.filter(c => c.userId === me.id).map(c => {
        const u = db.users.find(x => x.id === c.contactUserId);
        return { contactUserId: c.contactUserId, contactUser: u ? publicUser(u) : null };
      }).filter(c => c.contactUser);
      return ok(res, { data: myContacts });
    }
    if (p === '/api/v1/contacts' && req.method === 'POST') {
      const idf = String(body.identifier || '').trim();
      const target = db.users.find(u =>
        u.username.toLowerCase() === idf.replace('@', '').toLowerCase() ||
        normalizePhone(u.phone) === normalizePhone(idf) ||
        u.id === idf
      );
      if (!target) return bad(res, 'Пользователь не найден', 404);
      if (target.id === me.id) return bad(res, 'Нельзя добавить себя');
      if (!db.contacts.some(c => c.userId === me.id && c.contactUserId === target.id)) {
        db.contacts.push({ userId: me.id, contactUserId: target.id });
        saveDb();
      }
      return created(res, { ok: true, contact: publicUser(target) });
    }
    if (p === '/api/v1/contacts/sync' && req.method === 'POST') {
      const phones = (body.phones || []).map(normalizePhone).filter(Boolean);
      const existing = db.users.filter(u => phones.includes(u.phone));
      let added = 0;
      for (const u of existing) {
        if (u.id !== me.id && !db.contacts.some(c => c.userId === me.id && c.contactUserId === u.id)) {
          db.contacts.push({ userId: me.id, contactUserId: u.id }); added++;
        }
      }
      saveDb();
      return ok(res, { added, total: existing.length });
    }
    const contactDel = p.match(/^\/api\/v1\/contacts\/([^/]+)$/);
    if (contactDel && req.method === 'DELETE') {
      db.contacts = db.contacts.filter(c => !(c.userId === me.id && c.contactUserId === contactDel[1]));
      saveDb();
      return noContent(res);
    }

    // ── Chats ──
    if (p === '/api/v1/chats' && req.method === 'GET') {
      const includeArchived = q.get('include_archived') === 'true';
      const list = db.members
        .filter(m => m.userId === me.id && (includeArchived || !m.isArchived))
        .map(m => chatListJson(m, me.id))
        .filter(Boolean);
      list.sort((a, b) => (b.is_pinned - a.is_pinned) || (Date.parse(b.last_message_at || 0) - Date.parse(a.last_message_at || 0)));
      if (q.get('q')) {
        const query = q.get('q').toLowerCase();
        return ok(res, { data: list.filter(c => (c.title || '').toLowerCase().includes(query)) });
      }
      return ok(res, { data: list });
    }
    if (p === '/api/v1/chats' && req.method === 'POST') {
      if (body.type === 'group' || body.type === 'GROUP') {
        const chat = {
          id: uid('chat'), type: 'GROUP', title: body.title || 'Новая группа',
          avatarUrl: null, createdAt: now(), updatedAt: now(),
        };
        db.chats.push(chat);
        db.members.push({ chatId: chat.id, userId: me.id, role: 'OWNER', lastReadAt: now(), isMuted: false, isPinned: false, isArchived: false });
        for (const uid2 of (body.memberIds || [])) {
          if (uid2 !== me.id) db.members.push({ chatId: chat.id, userId: uid2, role: 'MEMBER', lastReadAt: null, isMuted: false, isPinned: false, isArchived: false });
        }
        saveDb();
        return created(res, { id: chat.id, type: 'group', title: chat.title, unread_count: 0, is_pinned: false, is_muted: false, is_archived: false });
      }
      // Личный чат: найдём собеседника
      const targetId = (body.memberIds && body.memberIds[0]) || body.targetUserId || body.userId;
      const target = db.users.find(u => u.id === targetId);
      if (!target) return bad(res, 'Собеседник не найден', 404);
      const chat = ensurePrivateChat(me.id, target.id);
      return created(res, { id: chat.id, type: 'private', title: chatTitleFor(chat, me.id), unread_count: 0, is_pinned: false, is_muted: false, is_archived: false });
    }
    const chatMatch = p.match(/^\/api\/v1\/chats\/([^/]+)$/);
    if (chatMatch) {
      const chatId = chatMatch[1];
      const chat = db.chats.find(c => c.id === chatId);
      const membership = db.members.find(m => m.chatId === chatId && m.userId === me.id);
      if (req.method === 'GET') {
        if (!chat) return notFound(res);
        if (!membership && !isMember(chatId, me.id)) return bad(res, 'Нет доступа', 403);
        const members = chatMembers(chatId).map(m => {
          const u = db.users.find(x => x.id === m.userId);
          return {
            user: u ? { id: u.id, username: u.username, displayName: u.displayName, display_name: u.displayName, avatarUrl: u.avatarUrl, isOnline: u.isOnline, lastSeen: u.lastSeen } : null,
            role: m.role, userId: m.userId,
          };
        }).filter(m => m.user);
        const peer = chat.type === 'PRIVATE' ? members.find(m => m.user.id !== me.id) : null;
        return ok(res, { id: chat.id, type: chat.type, title: chatTitleFor(chat, me.id), members, peer_id: peer ? peer.user.id : null });
      }
      if (req.method === 'PATCH') {
        if (!membership) return bad(res, 'Нет доступа', 403);
        if (body.title !== undefined && chat.type === 'GROUP') chat.title = body.title;
        if (body.is_muted !== undefined) membership.isMuted = !!body.is_muted;
        if (body.is_pinned !== undefined) membership.isPinned = !!body.is_pinned;
        if (body.is_archived !== undefined) membership.isArchived = !!body.is_archived;
        saveDb();
        return ok(res, { id: chat.id, ok: true });
      }
      if (req.method === 'DELETE') {
        db.members = db.members.filter(m => !(m.chatId === chatId && m.userId === me.id));
        saveDb();
        return noContent(res);
      }
    }
    const chatAction = p.match(/^\/api\/v1\/chats\/([^/]+)\/(pin|mute|archive)$/);
    if (chatAction && req.method === 'PATCH') {
      const membership = db.members.find(m => m.chatId === chatAction[1] && m.userId === me.id);
      if (!membership) return bad(res, 'Нет доступа', 403);
      const flag = body.pinned ?? body.muted ?? body.archived;
      if (chatAction[2] === 'pin') membership.isPinned = !!flag;
      if (chatAction[2] === 'mute') membership.isMuted = !!flag;
      if (chatAction[2] === 'archive') membership.isArchived = !!flag;
      saveDb();
      return ok(res, { ok: true });
    }
    const membersMatch = p.match(/^\/api\/v1\/chats\/([^/]+)\/members$/);
    if (membersMatch && req.method === 'GET') {
      if (!isMember(membersMatch[1], me.id)) return bad(res, 'Нет доступа', 403);
      const members = chatMembers(membersMatch[1]).map(m => {
        const u = db.users.find(x => x.id === m.userId);
        return {
          userId: m.userId, role: m.role,
          user: u ? { id: u.id, username: u.username, displayName: u.displayName, display_name: u.displayName, avatarUrl: u.avatarUrl, isOnline: u.isOnline, lastSeen: u.lastSeen } : null,
        };
      }).filter(m => m.user);
      return ok(res, { members });
    }
    if (membersMatch && req.method === 'POST') {
      if (!isMember(membersMatch[1], me.id)) return bad(res, 'Нет доступа', 403);
      for (const uid2 of (body.userIds || body.members || [])) {
        if (!isMember(membersMatch[1], uid2)) {
          db.members.push({ chatId: membersMatch[1], userId: uid2, role: 'MEMBER', lastReadAt: null, isMuted: false, isPinned: false, isArchived: false });
        }
      }
      saveDb();
      return created(res, { ok: true });
    }
    const memberDel = p.match(/^\/api\/v1\/chats\/([^/]+)\/members\/([^/]+)$/);
    if (memberDel && req.method === 'DELETE') {
      db.members = db.members.filter(m => !(m.chatId === memberDel[1] && m.userId === memberDel[2]));
      saveDb();
      return noContent(res);
    }
    const msgsMatch = p.match(/^\/api\/v1\/chats\/([^/]+)\/messages$/);
    if (msgsMatch && req.method === 'GET') {
      const chatId = msgsMatch[1];
      if (!isMember(chatId, me.id)) return bad(res, 'Нет доступа', 403);
      let msgs = db.messages.filter(m => m.chatId === chatId && !m.isDeleted);
      const afterId = q.get('after_id');
      if (afterId) {
        const after = db.messages.find(m => m.id === afterId);
        if (after) msgs = msgs.filter(m => m.createdAt > after.createdAt);
      }
      const before = q.get('before');
      if (before) msgs = msgs.filter(m => m.createdAt < before);
      const limit = parseInt(q.get('limit') || '50', 10);
      msgs = msgs.slice(-limit);
      return ok(res, msgs.map(m => messageJson(m, me.id)));
    }
    if (msgsMatch && req.method === 'DELETE') {
      if (!isMember(msgsMatch[1], me.id)) return bad(res, 'Нет доступа', 403);
      for (const m of db.messages.filter(m => m.chatId === msgsMatch[1])) { m.isDeleted = true; m.content = null; }
      saveDb();
      return noContent(res);
    }
    const exportMatch = p.match(/^\/api\/v1\/chats\/([^/]+)\/export$/);
    if (exportMatch && req.method === 'GET') {
      if (!isMember(exportMatch[1], me.id)) return bad(res, 'Нет доступа', 403);
      const chat = db.chats.find(c => c.id === exportMatch[1]);
      const msgs = db.messages.filter(m => m.chatId === chat.id && !m.isDeleted);
      return ok(res, {
        chat: { id: chat.id, title: chatTitleFor(chat, me.id), type: chat.type },
        messages: msgs.map(m => {
          const sender = db.users.find(u => u.id === m.senderId);
          return { id: m.id, sender: sender ? (sender.displayName || sender.username) : '?', type: m.type, content: m.content, createdAt: m.createdAt, isEdited: m.isEdited };
        }),
        exportedAt: now(),
      });
    }
    const reactMatch = p.match(/^\/api\/v1\/messages\/([^/]+)\/react$/);
    if (reactMatch && req.method === 'POST') {
      const m = db.messages.find(x => x.id === reactMatch[1]);
      if (!m) return notFound(res);
      const emoji = String(body.emoji || '');
      const existing = db.reactions.find(r => r.messageId === m.id && r.userId === me.id && r.emoji === emoji);
      if (existing) db.reactions = db.reactions.filter(r => r !== existing);
      else db.reactions.push({ messageId: m.id, userId: me.id, emoji });
      saveDb();
      broadcastToChat(m.chatId, 'message.updated', messageJson(m, null));
      return ok(res, { ok: true });
    }
    const msgMatch = p.match(/^\/api\/v1\/messages\/([^/]+)$/);
    if (msgMatch) {
      const m = db.messages.find(x => x.id === msgMatch[1]);
      if (!m) return notFound(res);
      if (req.method === 'GET') return ok(res, messageJson(m, me.id));
      if (req.method === 'PATCH') {
        if (m.senderId !== me.id) return bad(res, 'Можно править только свои сообщения', 403);
        m.content = body.content; m.isEdited = true; saveDb();
        broadcastToChat(m.chatId, 'message.updated', messageJson(m, null));
        return ok(res, messageJson(m, me.id));
      }
      if (req.method === 'DELETE') {
        if (m.senderId !== me.id) return bad(res, 'Можно удалять только свои сообщения', 403);
        m.isDeleted = true; m.content = null; saveDb();
        broadcastToChat(m.chatId, 'message.deleted', { id: m.id, chat_id: m.chatId });
        return noContent(res);
      }
    }

    // ── Calls ──
    if (p === '/api/v1/calls' && req.method === 'POST') {
      const call = {
        id: uid('call'), chatId: body.chatId || null, callerId: me.id,
        type: body.type || 'voice', status: 'RINGING',
        startedAt: now(), endedAt: null, durationSec: null,
        members: [me.id, ...(body.targetUserIds || [])],
      };
      db.calls.push(call); saveDb();
      return created(res, call);
    }
    if (p === '/api/v1/calls/history' && req.method === 'GET') {
      const list = db.calls.filter(c => c.members.includes(me.id)).slice(-50).reverse().map(c => {
        const caller = db.users.find(u => u.id === c.callerId);
        return {
          id: c.id, type: c.type, status: c.status.toLowerCase(),
          direction: c.callerId === me.id ? 'outgoing' : 'incoming',
          started_at: c.startedAt, duration_sec: c.durationSec,
          caller: caller ? { id: caller.id, display_name: caller.displayName, avatar_url: caller.avatarUrl } : null,
        };
      });
      return ok(res, { data: list });
    }

    // ── Sync (long-poll) ──
    if (p === '/api/v1/sync/poll' && req.method === 'GET') {
      const cursor = /^\d+-\d+$/.test(q.get('cursor') || '') ? (q.get('cursor') || '0-0') : '0-0';
      const waitSec = Math.min(Math.max(parseInt(q.get('wait') || '25', 10) || 25, 0), 30);
      const limit = Math.min(Math.max(parseInt(q.get('limit') || '100', 10) || 100, 1), 500);
      const deadline = Date.now() + waitSec * 1000;
      const check = () => {
        const list = db.events[me.id] || [];
        const cursorSeq = parseInt(cursor.split('-')[0], 10) || 0;
        const events = list.filter(e => (e._seq || 0) > cursorSeq).slice(0, limit)
          .map(e => ({ type: e.type, data: e.data, timestamp: e.timestamp }));
        return events;
      };
      const pollOnce = () => {
        const events = check();
        if (events.length > 0) {
          const list = db.events[me.id] || [];
          const last = list[list.length - 1];
          return ok(res, { events, cursor: eventCursor(last) });
        }
        if (Date.now() >= deadline) return ok(res, { events: [], cursor });
        setTimeout(pollOnce, 400);
      };
      return pollOnce();
    }
    if (p === '/api/v1/sync/cursor' && req.method === 'GET') {
      const list = db.events[me.id] || [];
      return ok(res, { cursor: eventCursor(list[list.length - 1]) });
    }
    const syncPosts = {
      '/api/v1/sync/send': ['chatId', 'type', 'content', 'replyTo', 'tempId'],
      '/api/v1/sync/typing': null,
      '/api/v1/sync/read': null,
      '/api/v1/sync/presence': null,
      '/api/v1/sync/call': null,
      '/api/v1/sync/p2p-signal': null,
    };
    if (p in syncPosts && req.method === 'POST') {
      const map = {
        '/api/v1/sync/send': { type: 'message.send', data: body },
        '/api/v1/sync/typing': { type: body.typing ? 'typing.start' : 'typing.stop', data: { chatId: body.chatId } },
        '/api/v1/sync/read': { type: 'read', data: body },
        '/api/v1/sync/presence': { type: 'presence', data: body },
        '/api/v1/sync/call': { type: body.signalType, data: { callId: body.callId, data: body.data } },
        '/api/v1/sync/p2p-signal': { type: 'p2p.signal', data: body },
      };
      const entry = map[p];
      const fakeWs = { userId: me.id, send: () => {}, readyState: 1 };
      handleWsMessage(fakeWs, { type: entry.type, data: entry.data });
      return ok(res, { ok: true, sent: true });
    }

    // ── Settings ──
    if (p === '/api/v1/settings' && req.method === 'GET') return ok(res, { notifications: true, privacy: 'EVERYONE' });
    if (p.startsWith('/api/v1/settings/') && (req.method === 'PATCH' || req.method === 'GET')) return ok(res, { ok: true });

    // ── Media (multipart-подобная загрузка и раздача) ──
    if (p === '/api/v1/media/upload' && req.method === 'POST') {
      const raw = rawBody;
      const ctype = req.headers['content-type'] || '';
      let buffer = raw, filename = 'file', mime = ctype.split(';')[0] || 'application/octet-stream';
      if (ctype.includes('multipart/form-data')) {
        const parsed = parseMultipart(raw, ctype);
        if (parsed) { buffer = parsed.data; filename = parsed.filename || filename; mime = parsed.contentType || mime; }
      } else if (ctype.startsWith('image/') || ctype.startsWith('video/') || ctype.startsWith('audio/')) {
        filename = `upload.${ctype.split('/')[1].split(';')[0]}`;
      }
      if (!buffer.length) return bad(res, 'Файл пуст');
      const id = uid('media');
      const safeName = filename.replace(/[^\w.\-]+/g, '_');
      const rel = `${me.id}/${Date.now()}_${safeName}`;
      const abs = path.join(MEDIA_DIR, rel);
      fs.mkdirSync(path.dirname(abs), { recursive: true });
      fs.writeFileSync(abs, buffer);
      const media = {
        id, ownerId: me.id,
        type: mime.startsWith('image/') ? 'image' : mime.startsWith('video/') ? 'video' : mime.startsWith('audio/') ? 'audio' : 'file',
        url: `${publicBaseUrl(req)}/media-files/${rel}`,
        thumbnailUrl: null, mimeType: mime, sizeBytes: buffer.length, filename: safeName,
      };
      db.media.push(media); saveDb();
      return created(res, media);
    }
    const mediaGet = p.match(/^\/api\/v1\/media\/([^/]+)$/);
    if (mediaGet && req.method === 'GET') {
      const m = db.media.find(x => x.id === mediaGet[1]);
      if (!m) return notFound(res);
      return ok(res, m);
    }

    // ── Прочее, что клиент опрашивает, — честные пустые ответы ──
    if (p === '/api/v1/stories' && req.method === 'GET') return ok(res, { data: [] });
    if (p === '/api/v1/stickers/packs' && req.method === 'GET') return ok(res, { data: [] });
    if (p === '/api/v1/nearby' && req.method === 'GET') return ok(res, { data: [] });
    if (p.startsWith('/api/v1/ai/') && req.method === 'POST') return bad(res, 'ИИ-функции недоступны на лайт-сервере', 501);

    return notFound(res);
  } catch (e) {
    console.error('[charo] ошибка обработки запроса:', e);
    return bad(res, 'Внутренняя ошибка сервера', 500);
  }
});

// ─── Вспомогательные функции HTTP ─────────────────────────────────
function requireAuth(req) {
  const h = req.headers['authorization'] || '';
  const token = h.startsWith('Bearer ') ? h.slice(7) : null;
  if (!token) return null;
  const payload = verifyToken(token);
  return payload ? { userId: payload.userId } : null;
}
function publicBaseUrl(req) {
  // Для медиа-ссылок: PUBLIC_BASE_URL (например, https://charo.onrender.com)
  if (process.env.PUBLIC_BASE_URL) return process.env.PUBLIC_BASE_URL.replace(/\/$/, '');
  const host = req.headers.host || `localhost:${PORT}`;
  const proto = req.headers['x-forwarded-proto'] || 'http';
  return `${proto}://${host}`;
}
function sendFile(res, filePath) {
  if (!fs.existsSync(filePath)) throw new Error('no file');
  const ext = path.extname(filePath).toLowerCase();
  const mimes = {
    '.html': 'text/html; charset=utf-8', '.js': 'application/javascript', '.mjs': 'application/javascript',
    '.css': 'text/css', '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg',
    '.svg': 'image/svg+xml', '.ico': 'image/x-icon', '.json': 'application/json; charset=utf-8',
    '.wasm': 'application/wasm', '.woff': 'font/woff', '.woff2': 'font/woff2', '.ttf': 'font/ttf',
    '.otf': 'font/otf', '.map': 'application/json', '.webp': 'image/webp', '.gif': 'image/gif',
  };
  const stat = fs.statSync(filePath);
  // Иммутабельные ассеты Flutter (hash в имени) кешируем агрессивно
  const immutable = /-[0-9a-f]{8,}\.(js|wasm|png|ttf|otf)$/.test(path.basename(filePath));
  const headers = {
    'Content-Type': mimes[ext] || 'application/octet-stream',
    'Content-Length': stat.size,
    'Access-Control-Allow-Origin': '*',
  };
  if (immutable) headers['Cache-Control'] = 'public, max-age=31536000, immutable';
  res.writeHead(200, headers);
  // Большие файлы (canvaskit, main.dart.js) стримим, мелкие отдаём целиком
  if (stat.size > 512 * 1024) {
    fs.createReadStream(filePath).pipe(res);
  } else {
    fs.createReadStream(filePath).pipe(res);
  }
}
function sendMediaFile(res, p) {
  const rel = decodeURIComponent(p.replace('/media-files/', ''));
  const abs = path.join(MEDIA_DIR, rel);
  if (!abs.startsWith(MEDIA_DIR) || !fs.existsSync(abs) || !fs.statSync(abs).isFile()) return notFound(res);
  const ext = path.extname(abs).toLowerCase();
  const mimes = { '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.gif': 'image/gif', '.webp': 'image/webp', '.mp4': 'video/mp4', '.webm': 'video/webm', '.mp3': 'audio/mpeg', '.ogg': 'audio/ogg', '.opus': 'audio/opus', '.pdf': 'application/pdf' };
  res.writeHead(200, { 'Content-Type': mimes[ext] || 'application/octet-stream', 'Access-Control-Allow-Origin': '*', 'Cache-Control': 'public, max-age=31536000' });
  fs.createReadStream(abs).pipe(res);
}
function parseMultipart(buffer, contentType) {
  const m = /boundary=(?:"([^"]+)"|([^;]+))/i.exec(contentType);
  if (!m) return null;
  const boundary = '--' + (m[1] || m[2]);
  const bBuf = Buffer.from(boundary);
  const start = buffer.indexOf(bBuf);
  if (start < 0) return null;
  const next = buffer.indexOf(bBuf, start + bBuf.length);
  if (next < 0) return null;
  const part = buffer.subarray(start + bBuf.length, next);
  const headerEnd = part.indexOf('\r\n\r\n');
  if (headerEnd < 0) return null;
  const headers = part.subarray(0, headerEnd).toString('utf8');
  const data = part.subarray(headerEnd + 4, part.length - 2); // срезать \r\n
  const nameM = /filename="([^"]*)"/.exec(headers);
  const ctM = /content-type:\s*([^\r\n]+)/i.exec(headers);
  return { data, filename: nameM ? nameM[1] : 'file', contentType: ctM ? ctM[1].trim() : 'application/octet-stream' };
}

// ─── WebSocket upgrade ─────────────────────────────────────────────
server.on('upgrade', (req, socket, head) => {
  const url = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
  if (url.pathname !== '/ws') { socket.destroy(); return; }
  const token = url.searchParams.get('token');
  const payload = token ? verifyToken(token) : null;
  const ws = acceptWebSocket(req, socket);
  if (ws && payload) attachUser(ws, payload.userId);
  if (head && head.length && ws) socket.emit('data', head);
});

// ─── Старт ─────────────────────────────────────────────────────────
loadDb();
fs.mkdirSync(MEDIA_DIR, { recursive: true });
// Персистентность через GitHub: тянем свежий снапшот, слушаем порт
(async () => {
  await ghRestoreDb();
  server.listen(PORT, () => {
    console.log('─'.repeat(60));
    console.log(`  ЧАРО лайт-сервер запущен: http://localhost:${PORT}`);
    console.log(`  Веб-клиент:                  http://localhost:${PORT}/`);
    console.log(`  WebSocket:                   ws://localhost:${PORT}/ws?token=…`);
    console.log(`  Данные:                      ${DB_FILE}`);
    console.log(`  GitHub-снапшоты:             ${GH_ENABLED ? `${GH_REPO} (ветка ${GH_BRANCH})` : 'выключены (нет CHARO_GITHUB_*)'}`);
    console.log('  Вход: регистрация → номер телефона → код из логов сервера');
    console.log('─'.repeat(60));
  });
})();

// Сохранение при остановке
function shutdown(sig) {
  try { if (saveTimer) { clearTimeout(saveTimer); } fs.writeFileSync(DB_FILE, JSON.stringify(db)); } catch {}
  // Синхронный лог: process.exit не даст буферизованному stdout утечь
  try { fs.writeSync(1, `\n[charo] ${sig}: база сохранена${GH_ENABLED ? ', отправляю снапшот в GitHub…' : ''}\n`); } catch {}
  if (!GH_ENABLED) process.exit(0);
  // Финальный снапшот в GitHub: держим процесс живым до завершения,
  // но не дольше 10 секунд (Render даёт ~30 сек на graceful shutdown)
  ghSnapshotDb().then(
    () => { try { fs.writeSync(1, '[charo] снапшот отправлен, сервер остановлен\n'); } catch {} process.exit(0); },
    (e) => { try { fs.writeSync(1, `[charo] снапшот не удался: ${e.message}\n`); } catch {} process.exit(0); },
  );
  const killer = setTimeout(() => process.exit(0), 10000);
  killer.unref();
}
process.on('SIGINT', () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));
