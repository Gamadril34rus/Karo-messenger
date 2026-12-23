// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import { FastifyInstance } from 'fastify';
import { z } from 'zod';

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

const addContactSchema = z.object({
  identifier: z.string().optional(),
  contactUserId: z.string().uuid().optional(),
}).refine(data => data.identifier || data.contactUserId, {
  message: 'Укажите identifier или contactUserId',
});

const syncSchema = z.object({
  phones: z.array(z.string()).min(1).max(1000),
});

// Пакетная проверка телефонной книги: кто из номеров уже в ЧАРО
// (только чтение — ничего не добавляет; для добавления есть /sync)
const lookupSchema = z.object({
  phones: z.array(z.string()).min(1).max(1000),
});

const blockSchema = z.object({
  userId: z.string().uuid(),
});

export async function contactsRoutes(fastify: FastifyInstance) {
  const { prisma } = fastify;

  // GET /contacts — Список контактов
  fastify.get('/', async (request, reply) => {
    const userId = request.userId!;

    const contacts = await prisma.contact.findMany({
      where: { userId, isBlocked: false },
      include: {
        contactUser: {
          select: { id: true, username: true, displayName: true, avatarUrl: true, isOnline: true, lastSeen: true },
        },
      },
      orderBy: { contactUser: { displayName: 'asc' } },
    });

    return reply.send({ data: contacts });
  });

  // POST /contacts — Добавить контакт
  fastify.post('/', {}, async (request, reply) => {
    const userId = request.userId!;
    const { identifier, contactUserId } = validateBody(addContactSchema, request.body);

    let targetId = contactUserId;

    if (!targetId && identifier) {
      const user = await prisma.user.findFirst({
        where: {
          OR: [{ username: identifier }, { phone: identifier }],
          status: 'ACTIVE',
        },
      });
      if (!user) return reply.code(404).send({ message: 'Пользователь не найден' });
      targetId = user.id;
    }

    if (!targetId) return reply.code(400).send({ message: 'Укажите идентификатор' });

    const contact = await prisma.contact.upsert({
      where: { userId_contactUserId: { userId, contactUserId: targetId } },
      create: { userId, contactUserId: targetId! },
      update: { isBlocked: false },
    });

    return reply.code(201).send(contact);
  });

  // DELETE /contacts/:id — Удалить контакт
  fastify.delete('/:id', async (request, reply) => {
    const { id } = request.params as { id: string };
    const userId = request.userId!;

    await prisma.contact.deleteMany({
      where: { userId, contactUserId: id },
    });

    return reply.code(204).send();
  });

  // POST /contacts/sync — Синхронизация телефонной книги
  // POST /contacts/lookup — Кто из номеров уже в ЧАРО (без добавления):
  // на вход — номера из телефонной книги, на выход — совпавшие пользователи
  // с ЧАРО-ID, чтобы можно было сразу писать через интернет
  fastify.post('/lookup', {}, async (request, reply) => {
    const userId = request.userId!;
    const { phones } = validateBody(lookupSchema, request.body);

    const digits = new Set<string>();
    for (const p of phones) {
      let d = p.replace(/\D/g, '');
      if (!d) continue;
      if (d.length === 11 && d.startsWith('8')) d = '7' + d.slice(1);
      if (d.length >= 10) digits.add(d.slice(-10));
    }
    if (digits.size === 0) return reply.send({ users: [] });

    const users = await prisma.user.findMany({
      where: { status: 'ACTIVE', id: { not: userId } },
      select: {
        id: true, username: true, displayName: true, avatarUrl: true,
        phone: true, nostrNpub: true, isOnline: true,
      },
      take: 1000,
    });
    const matched = users.filter(u => {
      const d = (u.phone ?? '').replace(/\D/g, '');
      if (!d) return false;
      const norm = d.length === 11 && d.startsWith('8') ? '7' + d.slice(1) : d;
      return digits.has(norm.length >= 10 ? norm.slice(-10) : norm);
    });
    return reply.send({ users: matched });
  });

  fastify.post('/sync', {}, async (request, reply) => {
    const userId = request.userId!;
    const { phones } = validateBody(syncSchema, request.body);

    // Как в мессенджерах: номера нормализуются (только цифры, 8… → 7…,
    // хвост из 10 цифр), так что «+7 999 123-45-67» из телефонной книги
    // совпадает с «89991234567», под которым человек регистрировался.
    const digits = new Set<string>();
    for (const p of phones) {
      let d = p.replace(/\D/g, '');
      if (!d) continue;
      if (d.length === 11 && d.startsWith('8')) d = '7' + d.slice(1);
      if (d.length >= 10) digits.add(d.slice(-10));
    }

    if (digits.size === 0) return reply.send({ added: 0, total: 0, users: [] });

    const candidates = await prisma.user.findMany({
      where: { status: 'ACTIVE', phone: { not: null }, id: { not: userId } },
      select: {
        id: true, username: true, displayName: true, avatarUrl: true,
        phone: true, nostrNpub: true, isOnline: true,
      },
      take: 1000,
    });

    const existingUsers = candidates.filter(u => {
      const d = (u.phone ?? '').replace(/\D/g, '');
      if (!d) return false;
      const norm = d.length === 11 && d.startsWith('8') ? '7' + d.slice(1) : d;
      return digits.has(norm.length >= 10 ? norm.slice(-10) : norm);
    });

    let addedCount = 0;
    for (const user of existingUsers) {
      try {
        await prisma.contact.upsert({
          where: { userId_contactUserId: { userId, contactUserId: user.id } },
          create: { userId, contactUserId: user.id },
          update: {},
        });
        addedCount++;
      } catch { /* already exists */ }
    }

    return reply.send({ added: addedCount, total: existingUsers.length, users: existingUsers });
  });

  // ─── POST /contacts/block — Заблокировать пользователя ────────────
  fastify.post('/block', {}, async (request, reply) => {
    const userId = request.userId!;
    const { userId: targetUserId } = validateBody(blockSchema, request.body);

    if (targetUserId === userId) {
      return reply.code(400).send({ message: 'Нельзя заблокировать самого себя' });
    }

    // Verify target user exists
    const targetUser = await prisma.user.findUnique({ where: { id: targetUserId } });
    if (!targetUser) {
      return reply.code(404).send({ message: 'Пользователь не найден' });
    }

    // Upsert blocked user record
    const blocked = await prisma.blockedUser.upsert({
      where: { blockerId_blockedUserId: { blockerId: userId, blockedUserId: targetUserId } },
      create: { blockerId: userId, blockedUserId: targetUserId },
      update: {},
    });

    // Also mark contact as blocked if it exists
    await prisma.contact.updateMany({
      where: { userId, contactUserId: targetUserId },
      data: { isBlocked: true },
    }).catch(() => {});

    return reply.code(200).send({ message: 'Пользователь заблокирован', blocked });
  });

  // ─── DELETE /contacts/block/:userId — Разблокировать пользователя ──
  fastify.delete('/block/:userId', async (request, reply) => {
    const { userId: targetUserId } = request.params as { userId: string };
    const userId = request.userId!;

    const blocked = await prisma.blockedUser.findUnique({
      where: { blockerId_blockedUserId: { blockerId: userId, blockedUserId: targetUserId } },
    });

    if (!blocked) {
      return reply.code(404).send({ message: 'Пользователь не в чёрном списке' });
    }

    await prisma.blockedUser.delete({
      where: { id: blocked.id },
    });

    // Also unmark contact block
    await prisma.contact.updateMany({
      where: { userId, contactUserId: targetUserId },
      data: { isBlocked: false },
    }).catch(() => {});

    return reply.code(200).send({ message: 'Пользователь разблокирован' });
  });

  // ─── GET /contacts/blocked — Список заблокированных ──────────────
  fastify.get('/blocked', async (request, reply) => {
    const userId = request.userId!;

    const blocked = await prisma.blockedUser.findMany({
      where: { blockerId: userId },
      include: {
        blockedUser: {
          select: { id: true, username: true, displayName: true, avatarUrl: true },
        },
      },
      orderBy: { createdAt: 'desc' },
    });

    return reply.send({ data: blocked });
  });
}
