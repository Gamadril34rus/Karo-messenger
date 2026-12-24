#!/usr/bin/env node
// Автотесты ЧАРО лайт-сервера: REST, WebSocket, long-poll, звонки,
// перезапуск с сохранением данных, CORS. Ноль зависимостей.
'use strict';

const { spawn } = require('child_process');
const http = require('http');
const crypto = require('crypto');
const path = require('path');
const fs = require('fs');
const os = require('os');

const PORT = 3999;
const BASE = `http://127.0.0.1:${PORT}`;
const DATA_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'charo-test-'));

let passed = 0, failed = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { passed++; console.log(`  ✓ ${name}`); }
  else { failed++; failures.push(name + (extra ? ` (${extra})` : '')); console.log(`  ✗ ${name}${extra ? ' — ' + extra : ''}`); }
}
const sleep = (ms) => new Promise(r => setTimeout(r, ms));

function req(method, p, { body, token, headers } = {}) {
  return new Promise((resolve, reject) => {
    const data = body ? JSON.stringify(body) : null;
    const r = http.request(BASE + p, {
      method,
      headers: {
        ...(data ? { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(data) } : {}),
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
        ...(headers || {}),
      },
    }, (res) => {
      const chunks = [];
      res.on('data', c => chunks.push(c));
      res.on('end', () => {
        let json = null;
        try { json = JSON.parse(Buffer.concat(chunks).toString()); } catch {}
        resolve({ status: res.statusCode, headers: res.headers, json, raw: Buffer.concat(chunks) });
      });
    });
    r.on('error', reject);
    if (data) r.write(data);
    r.end();
  });
}

// Мини-WS-клиент (текстовые фреймы)
function wsConnect(token) {
  return new Promise((resolve, reject) => {
    const key = crypto.randomBytes(16).toString('base64');
    const r = http.request(`${BASE}/ws?token=${token}`, { headers: { Connection: 'Upgrade', Upgrade: 'websocket', 'Sec-WebSocket-Key': key, 'Sec-WebSocket-Version': 13 } });
    r.on('upgrade', (res, socket, head) => {
      const client = {
        socket,
        events: [],
        waiters: [],
        onEvent: null,
        send: (obj) => {
          const payload = Buffer.from(JSON.stringify(obj));
          // Клиентские фреймы обязаны быть замаскированы
          const mask = crypto.randomBytes(4);
          const masked = Buffer.alloc(payload.length);
          for (let i = 0; i < payload.length; i++) masked[i] = payload[i] ^ mask[i % 4];
          let header;
          if (payload.length < 126) { header = Buffer.alloc(2); header[1] = 0x80 | payload.length; }
          else { header = Buffer.alloc(4); header[1] = 0x80 | 126; header.writeUInt16BE(payload.length, 2); }
          header[0] = 0x81;
          socket.write(Buffer.concat([header, mask, masked]));
        },
        waitFor: (type, timeoutMs = 3000, pred) => new Promise((res2, rej2) => {
          const found = client.events.find(e => e.type === type && (!pred || pred(e)));
          if (found) return res2(found);
          const t = setTimeout(() => rej2(new Error(`timeout waiting ${type}`)), timeoutMs);
          client.waiters.push({ type, pred, res: res2, t });
        }),
      };
      let buf = head || Buffer.alloc(0);
      socket.on('data', (chunk) => {
        buf = Buffer.concat([buf, chunk]);
        while (true) {
          if (buf.length < 2) break;
          const len = buf[1] & 0x7f;
          let off = 2, plen = len;
          if (len === 126) { if (buf.length < 4) break; plen = buf.readUInt16BE(2); off = 4; }
          else if (len === 127) { if (buf.length < 10) break; plen = Number(buf.readBigUInt64BE(2)); off = 10; }
          if (buf.length < off + plen) break;
          const payload = buf.subarray(off, off + plen);
          buf = buf.subarray(off + plen);
          if ((buf.length === 0)) { /* кадр целиком */ }
          try {
            const ev = JSON.parse(payload.toString());
            client.events.push(ev);
            client.waiters = client.waiters.filter(w => {
              if (w.type === ev.type && (!w.pred || w.pred(ev))) { clearTimeout(w.t); w.res(ev); return false; }
              return true;
            });
          } catch {}
        }
      });
      resolve(client);
    });
    r.on('response', (res) => reject(new Error('no upgrade: ' + res.statusCode)));
    r.on('error', reject);
    r.end();
  });
}

let server = null;
function startServer() {
  return new Promise((resolve) => {
    server = spawn(process.execPath, [path.join(__dirname, '..', 'server.js')], {
      env: { ...process.env, PORT: String(PORT), CHARO_DATA_DIR: DATA_DIR },
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    let out = '';
    server.stdout.on('data', d => { out += d; });
    server.stderr.on('data', d => { out += d; });
    server._log = () => out;
    const wait = setInterval(() => {
      http.get(`${BASE}/api/v1/health`, (res) => {
        clearInterval(wait);
        resolve();
      }).on('error', () => {});
    }, 200);
  });
}
function stopServer(sig = 'SIGINT') {
  return new Promise((resolve) => {
    if (!server) return resolve();
    server.on('exit', resolve);
    server.kill(sig);
    setTimeout(() => { try { server.kill('SIGKILL'); } catch {} resolve(); }, 3000);
  });
}

async function registerAndLogin(phone, username, name) {
  await req('POST', '/api/v1/auth/register', { body: { username, display_name: name, phone, consent_given: true, age_confirmed: true, terms_accepted: true } });
  const login = await req('POST', '/api/v1/auth/login', { body: { identifier: phone, method: 'phone' } });
  const verify = await req('POST', '/api/v1/auth/verify', { body: { identifier: phone, code: login.json.code, method: 'phone' } });
  return { token: verify.json.access_token, user: verify.json.user, code: login.json.code };
}

(async () => {
  console.log('Запуск сервера на порту', PORT, '(данные:', DATA_DIR + ')');
  await startServer();
  let alice, bob;

  // ─── 1. Health и CORS ─────────────────────────────────────
  console.log('\n[1] Health + CORS');
  {
    const h = await req('GET', '/api/v1/health');
    check('health 200', h.status === 200 && h.json.status === 'ok');
    const pre = await req('OPTIONS', '/api/v1/chats', { headers: { 'Access-Control-Request-Method': 'GET', Origin: 'http://localhost:8080' } });
    check('CORS preflight 204', pre.status === 204);
    check('CORS allow-origin *', pre.headers['access-control-allow-origin'] === '*');
    const g = await req('GET', '/api/v1/chats');
    check('без токена → 401', g.status === 401);
  }

  // ─── 2. Регистрация и OTP-вход ────────────────────────────
  console.log('\n[2] Регистрация и вход');
  {
    const dup = await req('POST', '/api/v1/auth/register', { body: { username: 'alice', display_name: 'Алиса Тест', phone: '+79990000001', consent_given: true, age_confirmed: true, terms_accepted: true } });
    check('регистрация 201', dup.status === 201);
    const dup2 = await req('POST', '/api/v1/auth/register', { body: { username: 'alice', display_name: 'A', phone: '+79990000002', consent_given: true, age_confirmed: true, terms_accepted: true } });
    check('дубликат username → 409', dup2.status === 409);
    const badCode = await req('POST', '/api/v1/auth/verify', { body: { identifier: '+79990000001', code: '000000', method: 'phone' } });
    check('неверный код → 401', badCode.status === 401);
    alice = await registerAndLogin('+79990000001', 'alice', 'Алиса Тест');
    check('вход по OTP выдаёт токены', !!alice.token && alice.user.username === 'alice');
    check('user содержит display_name', alice.user.display_name === 'Алиса Тест');
    bob = await registerAndLogin('+79990000002', 'bob', 'Боб Тест');
    check('второй пользователь вошёл', !!bob.token);
    const me = await req('GET', '/api/v1/users/me', { token: alice.token });
    check('GET /users/me', me.status === 200 && me.json.username === 'alice');
    const bad = await req('GET', '/api/v1/users/me', { token: 'x' + alice.token });
    check('битый токен → 401', bad.status === 401);
  }

  // ─── 3. Контакты и поиск ──────────────────────────────────
  console.log('\n[3] Контакты и поиск');
  {
    const add = await req('POST', '/api/v1/contacts', { token: alice.token, body: { identifier: '@bob' } });
    check('добавление контакта по @username', add.status === 201);
    const list = await req('GET', '/api/v1/contacts', { token: alice.token });
    check('контакты в списке', (list.json.data || []).some(c => c.contactUser.username === 'bob'));
    const search = await req('GET', '/api/v1/users/search?q=bob', { token: alice.token });
    check('глобальный поиск находит bob', (search.json.users || []).some(u => u.username === 'bob'));
    check('поиск отдаёт isOnline-поля', search.json.users[0] && 'isOnline' in search.json.users[0]);
    const byPhone = await req('GET', '/api/v1/users/by-phone?phone=+79990000002', { token: alice.token });
    check('поиск по телефону', (byPhone.json.users || []).some(u => u.username === 'bob'));
    const sync = await req('POST', '/api/v1/contacts/sync', { token: bob.token, body: { phones: ['+7 999 000 00 01'] } });
    check('синхронизация телефонной книги', sync.json.added === 1);
  }

  // ─── 4. Чаты и сообщения (REST) ───────────────────────────
  console.log('\n[4] Чаты и сообщения');
  let chatId;
  {
    const create = await req('POST', '/api/v1/chats', { token: alice.token, body: { type: 'private', memberIds: [bob.user.id] } });
    check('создание личного чата', create.status === 201 && create.json.id);
    chatId = create.json.id;
    const again = await req('POST', '/api/v1/chats', { token: alice.token, body: { type: 'private', memberIds: [bob.user.id] } });
    check('повторное создание даёт тот же чат', again.json.id === chatId);
    const info = await req('GET', `/api/v1/chats/${chatId}`, { token: alice.token });
    check('chat info + peer_id', info.status === 200 && info.json.peer_id === bob.user.id);
    check('chat title = имя собеседника', info.json.title === 'Боб Тест');
    const msgsEmpty = await req('GET', `/api/v1/chats/${chatId}/messages`, { token: alice.token });
    check('пустая история', msgsEmpty.status === 200 && msgsEmpty.json.length === 0);
    const forbidden = await req('GET', `/api/v1/chats/${chatId}/messages`, { token: (await registerAndLogin('+79990000003', 'carol', 'Кэрол')).token });
    check('чужой не читает сообщения (403)', forbidden.status === 403);
  }

  // ─── 5. WebSocket ─────────────────────────────────────────
  console.log('\n[5] WebSocket');
  {
    const wsA = await wsConnect(alice.token);
    const wsB = await wsConnect(bob.token);
    wsA.send({ type: 'ping', data: {} });
    const pong = await wsA.waitFor('pong');
    check('ping → pong', !!pong);

    wsA.send({ type: 'message.send', data: { chatId, type: 'text', content: { text: 'Привет от Алисы!' }, tempId: 't1' } });
    const gotB = await wsB.waitFor('message.new');
    check('сообщение дошло Бобу по WS', gotB.data.content && gotB.data.content.text === 'Привет от Алисы!');
    check('формат: chat_id/sender_id/created_at', gotB.data.chat_id === chatId && !!gotB.data.sender_id && !!gotB.data.created_at);
    const statusA = await wsA.waitFor('message.status');
    check('статус доставки отправителю', statusA.data.status === 'sent' && statusA.data.tempId === 't1');

    // typing
    wsA.send({ type: 'typing.start', data: { chatId } });
    const typing = await wsB.waitFor('typing');
    check('typing-событие', typing.data.chatId === chatId);

    // прочтение
    wsB.send({ type: 'read', data: { chatId, lastMessageId: gotB.data.id } });
    const read = await wsA.waitFor('message.status', 3000, e => e.data.status === 'read');
    check('статус прочтения', read.data.status === 'read');

    // редактирование и удаление
    wsA.send({ type: 'message.update', data: { messageId: gotB.data.id, content: { text: 'Изменённое' } } });
    const upd = await wsB.waitFor('message.updated');
    check('message.updated', upd.data.content && upd.data.content.text === 'Изменённое');
    wsA.send({ type: 'message.delete', data: { messageId: gotB.data.id } });
    const del = await wsB.waitFor('message.deleted');
    check('message.deleted', del.data.id === gotB.data.id);
    const hist = await req('GET', `/api/v1/chats/${chatId}/messages`, { token: alice.token });
    check('удалённое не приходит в истории', hist.json.length === 0);

    wsA.socket.destroy(); wsB.socket.destroy();
  }

  // ─── 6. Long-poll (REST-fallback) ─────────────────────────
  console.log('\n[6] Long-poll');
  {
    // Боб шлёт через REST /sync/send, Алиса получает через /sync/poll
    const cursor0 = await req('GET', '/api/v1/sync/cursor', { token: alice.token });
    const sendRes = await req('POST', '/api/v1/sync/send', { token: bob.token, body: { chatId, type: 'text', content: { text: 'Long-poll привет' } } });
    check('REST /sync/send ok', sendRes.json.ok === true);
    const poll = await req('GET', '/api/v1/sync/poll?wait=5&cursor=' + encodeURIComponent(cursor0.json.cursor), { token: alice.token });
    const ev = (poll.json.events || []).find(e => e.type === 'message.new');
    check('long-poll доставил message.new', !!ev && ev.data.content.text === 'Long-poll привет');
    check('long-poll отдаёт cursor', typeof poll.json.cursor === 'string' && /\d/.test(poll.json.cursor));
  }

  // ─── 7. Звонки (сигналинг) ────────────────────────────────
  console.log('\n[7] Звонки');
  {
    const wsA = await wsConnect(alice.token);
    const wsB = await wsConnect(bob.token);
    wsA.send({ type: 'call.initiate', data: { targetUserId: bob.user.id, type: 'voice' } });
    const inc = await wsB.waitFor('call.incoming');
    check('call.incoming Бобу', inc.data.callerId === alice.user.id && inc.data.callerName === 'Алиса Тест');
    const callId = inc.data.callId;
    wsA.send({ type: 'call.offer', data: { callId, data: { sdp: 'v=0 fake', type: 'offer' } } });
    const offer = await wsB.waitFor('call.offer');
    check('call.offer ретранслирован', offer.data.data.sdp === 'v=0 fake');
    wsB.send({ type: 'call.answer', data: { callId, data: { sdp: 'v=0 answer', type: 'answer' } } });
    const answer = await wsA.waitFor('call.answer');
    check('call.answer ретранслирован', answer.data.data.type === 'answer');
    wsB.send({ type: 'call.ice', data: { callId, data: { candidate: 'x' } } });
    const ice = await wsA.waitFor('call.ice');
    check('call.ice ретранслирован', ice.data.data.candidate === 'x');
    wsB.send({ type: 'call.hangup', data: { callId, reason: 'declined' } });
    const hang = await wsA.waitFor('call.hangup');
    check('call.hangup', hang.data.reason === 'declined');
    const hist = await req('GET', '/api/v1/calls/history', { token: alice.token });
    check('история звонков', hist.json.data.length === 1 && hist.json.data[0].status === 'declined');
    wsA.socket.destroy(); wsB.socket.destroy();
  }

  // ─── 8. Список чатов: unread, закрепление, заголовок ──────
  console.log('\n[8] Список чатов');
  {
    await req('POST', '/api/v1/sync/send', { token: bob.token, body: { chatId, type: 'text', content: { text: 'Непрочитанное' } } });
    const chats = await req('GET', '/api/v1/chats', { token: alice.token });
    const c = (chats.json.data || []).find(x => x.id === chatId);
    check('чат в списке с заголовком собеседника', c && c.title === 'Боб Тест');
    check('unread_count = 2 (оба от Боба)', c && c.unread_count === 2, `факт: ${c && c.unread_count}`);
    check('is_online-поле присутствует', c && typeof c.is_online === 'boolean');
    const pin = await req('PATCH', `/api/v1/chats/${chatId}/pin`, { token: alice.token, body: { pinned: true } });
    check('закрепление чата', pin.json.ok === true);
    const chats2 = await req('GET', '/api/v1/chats', { token: alice.token });
    const c2 = chats2.json.data.find(x => x.id === chatId);
    check('is_pinned сохранился', c2 && c2.is_pinned === true);
  }

  // ─── 9. Группы ────────────────────────────────────────────
  console.log('\n[9] Группы');
  {
    const carol = await registerAndLogin('+79990000003', 'carol', 'Кэрол Тест');
    const g = await req('POST', '/api/v1/chats', { token: alice.token, body: { type: 'group', title: 'Тестовая группа', memberIds: [bob.user.id, carol.user.id] } });
    check('создание группы', g.status === 201 && g.json.id);
    const gi = await req('GET', `/api/v1/chats/${g.json.id}`, { token: carol.token });
    check('участник видит группу', gi.json.title === 'Тестовая группа');
    check('в группе 3 участника', gi.json.members.length === 3);
    await req('POST', '/api/v1/sync/send', { token: carol.token, body: { chatId: g.json.id, type: 'text', content: { text: 'Всем привет' } } });
    const gm = await req('GET', `/api/v1/chats/${g.json.id}/messages`, { token: bob.token });
    check('сообщение в группе читается', gm.json.length === 1 && gm.json[0].content.text === 'Всем привет');
  }

  // ─── 10. Медиа ────────────────────────────────────────────
  console.log('\n[10] Медиа');
  {
    // multipart/form-data вручную
    const boundary = '----charoTest' + Date.now();
    const fileContent = Buffer.from([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4, 5]);
    const body = Buffer.concat([
      Buffer.from(`--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="test.png"\r\nContent-Type: image/png\r\n\r\n`),
      fileContent,
      Buffer.from(`\r\n--${boundary}--\r\n`),
    ]);
    const up = await new Promise((resolve, reject) => {
      const r = http.request(`${BASE}/api/v1/media/upload`, {
        method: 'POST',
        headers: {
          'Content-Type': `multipart/form-data; boundary=${boundary}`,
          'Content-Length': body.length,
          Authorization: `Bearer ${alice.token}`,
        },
      }, (res) => {
        const chunks = [];
        res.on('data', c => chunks.push(c));
        res.on('end', () => resolve({ status: res.statusCode, json: JSON.parse(Buffer.concat(chunks).toString()) }));
      });
      r.on('error', reject);
      r.write(body);
      r.end();
    });
    check('загрузка файла 201', up.status === 201 && up.json.url);
    check('файл в медиа-списке сервера', up.json.sizeBytes === fileContent.length);
    const fileRes = await new Promise((resolve, reject) => {
      http.get(up.json.url, resolve).on('error', reject);
    });
    const chunks = [];
    await new Promise((res2) => { fileRes.on('data', c => chunks.push(c)); fileRes.on('end', res2); });
    check('файл раздаётся по URL', Buffer.concat(chunks).equals(fileContent));
    check('content-type image/png', fileRes.headers['content-type'] === 'image/png');
  }

  // ─── 11. Перезапуск: данные живы ──────────────────────────
  console.log('\n[11] Перезапуск сервера');
  {
    await stopServer();
    await sleep(300);
    await startServer();
    const relogin = await req('POST', '/api/v1/auth/login', { body: { identifier: '+79990000001', method: 'phone' } });
    const verify = await req('POST', '/api/v1/auth/verify', { body: { identifier: '+79990000001', code: relogin.json.code, method: 'phone' } });
    check('повторный вход после рестарта', verify.status === 200 && verify.json.access_token);
    const t2 = verify.json.access_token;
    const chats = await req('GET', '/api/v1/chats', { token: t2 });
    const c = (chats.json.data || []).find(x => x.title === 'Боб Тест');
    check('чат сохранился после рестарта', !!c);
    const msgs = await req('GET', `/api/v1/chats/${c.id}/messages`, { token: t2 });
    check('сообщения сохранились после рестарта', msgs.json.length >= 2);
    const ws = await wsConnect(t2);
    ws.send({ type: 'ping', data: {} });
    let wsOkAfterRestart = false;
    try { await ws.waitFor('pong'); wsOkAfterRestart = true; } catch {}
    check('WS работает после рестарта', wsOkAfterRestart);
    ws.socket.destroy();
    // refresh-токен с прошлого запуска жив? (HMAC-секрет случайный при каждом запуске —
    // это ожидаемое поведение одного процесса; проверяем только refresh внутри сессии)
    const ref = await req('POST', '/api/v1/auth/refresh', { body: { refresh_token: 'garbage' } });
    check('мусорный refresh → 401', ref.status === 401);
  }

  await stopServer();

  console.log('\n' + '═'.repeat(50));
  console.log(`Итого: ${passed} ✓, ${failed} ✗`);
  if (failures.length) {
    console.log('Провалы:');
    failures.forEach(f => console.log('  - ' + f));
    process.exit(1);
  }
  console.log('ВСЕ ТЕСТЫ ЗЕЛЁНЫЕ');
  process.exit(0);
})().catch(async (e) => {
  console.error('ТЕСТ УПАЛ:', e);
  try { await stopServer(); } catch {}
  process.exit(1);
});
