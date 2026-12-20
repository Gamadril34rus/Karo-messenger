// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
/**
 * ЧАРО — Sync Module (anti-block fallback)
 *
 * REST-транспорт для клиентов, у которых WebSocket блокируется DPI/TSPU.
 * События WS зеркалируются в Redis Stream `sync:events:{userId}`
 * (см. ConnectionManager.sendToUser), а этот модуль отдаёт их по HTTP:
 *
 *   GET  /sync/poll?cursor=<id>&wait=<sec>  — long-polling событий
 *   GET  /sync/cursor                       — текущий курсор (пропустить бэклог)
 *   GET  /sync/net-probe?size=<bytes>       — проба полосы для авто-детекции ЧС
 *   POST /sync/send                         — отправка сообщения (как WS message.send)
 *   POST /sync/typing                       — индикатор набора
 *   POST /sync/read                         — отметка прочтения
 *   POST /sync/presence                     — присутствие
 *   POST /sync/call                         — ретрансляция WebRTC-сигналов
 *   POST /sync/p2p-signal                   — сигналинг P2P-передачи файлов
 *
 * Long-polling выглядит как обычный HTTPS-трафик, поэтому проходит там,
 * где WSS детектится и рвётся. Для шифрования E2EE ничего не меняется —
 * payload уже зашифрован на клиенте.
 */

import { FastifyInstance } from 'fastify';
import { z } from 'zod';
import crypto from 'crypto';

import {
  getSharedManager,
  handleMessageSend,
  handleTyping,
  handleRead,
  handleCallSignal,
  handleP2pSignal,
} from '../../ws/connection';

// ─── Validation helper ─────────────────────────────────────────────

function validateBody<T>(schema: import('zod').ZodSchema<T>, body: unknown): T {
  const result = schema.safeParse(body);
  if (!result.success) {
    const err = new Error(result.error.issues[0]?.message || 'Validation error') as any;
    err.statusCode = 400;
    throw err;
  }
  return result.data;
}

const sendSchema = z.object({
  chatId: z.string().min(1),
  type: z.string().min(1).max(32),
  content: z.record(z.string(), z.unknown()),
  replyTo: z.string().optional(),
  tempId: z.string().optional(),
});

const typingSchema = z.object({
  chatId: z.string().min(1),
  typing: z.boolean(),
});

const readSchema = z.object({
  chatId: z.string().min(1),
  lastMessageId: z.string().min(1),
});

const presenceSchema = z.object({
  status: z.enum(['online', 'offline', 'away']),
});

const callSchema = z.object({
  signalType: z.enum(['call.offer', 'call.answer', 'call.ice']),
  callId: z.string().min(1),
  data: z.unknown(),
});

const p2pSignalSchema = z.object({
  targetUserId: z.string().min(1),
  transferId: z.string().min(1).max(64),
  signal: z.enum(['offer', 'answer', 'reject', 'cancel']),
  payload: z.unknown().optional(),
});

// ─── Redis Stream helpers ──────────────────────────────────────────

interface StreamEvent {
  id: string;
  type: string;
  data: Record<string, unknown>;
  timestamp: number;
}

function parseStreamEntries(
  entries: [string, string[]][] | null | undefined,
): StreamEvent[] {
  if (!entries) return [];
  const events: StreamEvent[] = [];
  for (const [id, fields] of entries) {
    // fields = ['payload', '<json>']
    const idx = fields.indexOf('payload');
    if (idx < 0) continue;
    try {
      const raw = JSON.parse(fields[idx + 1]) as {
        type: string;
        data: Record<string, unknown>;
        timestamp?: number;
      };
      events.push({
        id,
        type: raw.type,
        data: raw.data ?? {},
        timestamp: raw.timestamp ?? Number(id.split('-')[0]),
      });
    } catch {
      // битая запись — пропускаем
    }
  }
  return events;
}

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

// ─── Routes ────────────────────────────────────────────────────────

export async function syncRoutes(fastify: FastifyInstance) {
  const { prisma, redis } = fastify;

  // GET /sync/poll?cursor=0-0&wait=25&limit=100 — long-polling
  //
  // Сразу отдаёт накопленные события после `cursor`. Если их нет и wait>0 —
  // ждёт до `wait` секунд (шаг 400 мс), пока что-то не придёт, и отдаёт.
  // Ответ: { events: [{id, type, data, timestamp}], cursor }
  fastify.get('/poll', async (request, reply) => {
    const userId = request.userId!;
    const query = request.query as Record<string, string>;

    const cursorRaw = query.cursor ?? '0';
    const cursor = /^\d+-\d+$/.test(cursorRaw) ? cursorRaw : '0-0';
    const wait = Math.min(Math.max(Number(query.wait ?? '25'), 0), 30);
    const limit = Math.min(Math.max(Number(query.limit ?? '100'), 1), 500);

    const streamKey = `sync:events:${userId}`;
    const deadline = Date.now() + wait * 1000;

    let events: StreamEvent[] = [];
    let lastCursor = cursor;

    while (true) {
      const result = await redis.xread(
        'COUNT', limit,
        'STREAMS', streamKey,
        cursor === '0-0' ? '0' : cursor,
      );

      // xread возвращает массив пар [streamKey, entries] (node-redis):
      // берём первую пару — стрим у нас всегда один.
      const keyEntry = (result as [string, [string, string[]][]][] | null)?.[0];
      events = parseStreamEntries(keyEntry?.[1]);

      if (events.length > 0) {
        lastCursor = events[events.length - 1].id;
        break;
      }

      if (Date.now() >= deadline) break;
      await sleep(400);
    }

    return reply.send({ events, cursor: lastCursor });
  });

  // GET /sync/cursor — последний ID в стриме (для пропуска бэклога)
  fastify.get('/cursor', async (request, reply) => {
    const userId = request.userId!;
    const result = await redis.xrevrange(
      `sync:events:${userId}`,
      '+', '-',
      'COUNT', 1,
    );
    const lastId = (result as [string, string[]][] | null)?.[0]?.[0] ?? '0-0';
    return reply.send({ cursor: lastId });
  });

  // GET /sync/net-probe?size=12288 — проба пропускной способности.
  //
  // Отдаёт ровно `size` байт псевдослучайных данных. Клиент
  // (NetworkQualityMonitor) меряет время получения и считает
  // Кбит/с = size * 8 / elapsed_ms. Так мессенджер сам замечает, что
  // оператор порезал сеть до H/Edge при объявлении ЧС, и уходит в
  // экономный режим — сообщения доходят, как у аськи на диал-апе.
  //
  // Почему псевдослучайные байты, а не нули: нули сожмёт любой
  // gzip-прокси по пути, и замер полосы превратится в замер
  // компрессии. Случайные данные несжимаемы — меряем честную полосу.
  //
  // Размер зажат в 256..131072 байт: клиенту хватает 12 КБ, а больше
  // эндпоинт раздавать не должен (защита от трафик-абуза).
  fastify.get('/net-probe', {
    config: { rateLimit: { max: 30, timeWindow: '1 minute' } },
  }, async (request, reply) => {
    const query = request.query as Record<string, string>;
    const parsed = Number.parseInt(query.size ?? '12288', 10);
    const size = Number.isFinite(parsed)
      ? Math.min(Math.max(parsed, 256), 131072)
      : 12288;

    reply.header('Content-Type', 'application/octet-stream');
    // Кэш убил бы смысл замера: ответ из кэша — это не полоса сети
    reply.header('Cache-Control', 'no-store, no-cache, must-revalidate');
    reply.header('Content-Length', String(size));
    return reply.send(crypto.randomBytes(size));
  });

  // POST /sync/send — отправка сообщения (аналог WS message.send)
  fastify.post('/send', async (request, reply) => {
    const userId = request.userId!;
    const body = validateBody(sendSchema, request.body);

    const manager = getSharedManager();
    if (!manager) {
      return reply.status(503).send({ error: 'Realtime layer unavailable' });
    }

    await handleMessageSend(manager, prisma, userId, {
      type: 'message.send',
      data: body as unknown as Record<string, unknown>,
    });

    return reply.send({ sent: true });
  });

  // POST /sync/typing — индикатор набора текста
  fastify.post('/typing', async (request, reply) => {
    const userId = request.userId!;
    const body = validateBody(typingSchema, request.body);

    const manager = getSharedManager();
    if (!manager) {
      return reply.status(503).send({ error: 'Realtime layer unavailable' });
    }

    await handleTyping(manager, prisma, userId, body.chatId, body.typing);
    return reply.send({ ok: true });
  });

  // POST /sync/read — отметка прочтения
  fastify.post('/read', async (request, reply) => {
    const userId = request.userId!;
    const body = validateBody(readSchema, request.body);

    const manager = getSharedManager();
    if (!manager) {
      return reply.status(503).send({ error: 'Realtime layer unavailable' });
    }

    await handleRead(manager, prisma, redis, userId, {
      type: 'read',
      data: body as unknown as Record<string, unknown>,
    });
    return reply.send({ ok: true });
  });

  // POST /sync/presence — присутствие
  fastify.post('/presence', async (request, reply) => {
    const userId = request.userId!;
    const body = validateBody(presenceSchema, request.body);

    const manager = getSharedManager();
    if (!manager) {
      return reply.status(503).send({ error: 'Realtime layer unavailable' });
    }

    await manager.updatePresence(userId, body.status);
    return reply.send({ ok: true });
  });

  // POST /sync/call — ретрансляция WebRTC-сигналов (offer/answer/ice)
  fastify.post('/call', async (request, reply) => {
    const userId = request.userId!;
    const body = validateBody(callSchema, request.body);

    const manager = getSharedManager();
    if (!manager) {
      return reply.status(503).send({ error: 'Realtime layer unavailable' });
    }

    await handleCallSignal(manager, prisma, {
      type: body.signalType,
      data: {
        callId: body.callId,
        data: body.data,
        from: userId,
      },
    });
    return reply.send({ ok: true });
  });

  // POST /sync/p2p-signal — сигналинг P2P-передачи файлов (WebRTC).
  //
  // Сервер видит ТОЛЬКО сигнальные сообщения (offer/answer/reject/cancel),
  // сами байты файла идут напрямую между устройствами через WebRTC
  // DataChannel (DTLS). Сервер ничего не хранит и не пересылает.
  // Работает и когда WSS заблокирован DPI — это обычный HTTPS POST.
  fastify.post('/p2p-signal', {
    config: { rateLimit: { max: 60, timeWindow: '1 minute' } },
  }, async (request, reply) => {
    const userId = request.userId!;
    const body = validateBody(p2pSignalSchema, request.body);

    const manager = getSharedManager();
    if (!manager) {
      return reply.status(503).send({ error: 'Realtime layer unavailable' });
    }

    await handleP2pSignal(manager, prisma, userId, {
      type: 'p2p.signal',
      data: body as unknown as Record<string, unknown>,
    });
    return reply.send({ ok: true });
  });
}
