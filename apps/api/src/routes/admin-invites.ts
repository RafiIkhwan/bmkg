import { zValidator } from '@hono/zod-validator';
import { desc, eq } from 'drizzle-orm';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import { invitations, users } from '../db/schema.ts';
import { ApiError, idParam, validationHook, textSchema, strictJsonBody, strictUrlEncoding } from '../lib/http.ts';
import { inviteLink, issueInvitation, sendInvite, stateOf, type Invitation } from '../lib/invitations.ts';
import { requireAdmin } from '../middleware/admin.ts';

const inviteBody = z.object({
  email: textSchema.trim().toLowerCase().pipe(z.email('Format email tidak valid. Periksa penulisannya, mis. nama@email.com.')),
});

const toJson = (row: Invitation, invitedByName: string | null) => ({
  id: row.id,
  email: row.email,
  // pending | expired | accepted | revoked -> "Menunggu" | "Kedaluwarsa" | "Bergabung" | "Dibatalkan" (SCR-11)
  status: stateOf(row),
  invitedByName,
  expiresAt: row.expiresAt.toISOString(),
  acceptedAt: row.acceptedAt?.toISOString() ?? null,
  createdAt: row.createdAt.toISOString(),
});

// SCR-11 "Kelola Undangan". Everything here needs role = admin, checked against the database on each call.
export const adminInviteRoutes = new Hono<AppEnv>()
  .use(requireAdmin)
  .get('/', async (c) => {
    const rows = await c.var.db
      .select({ invitation: invitations, inviterName: users.name })
      .from(invitations)
      .leftJoin(users, eq(users.id, invitations.invitedBy))
      .orderBy(desc(invitations.createdAt), desc(invitations.id))
      .limit(200);
    return c.json({ invitations: rows.map((r) => toJson(r.invitation, r.inviterName)) });
  })
  // Inviting again (also the "Kirim Ulang" button) rotates the token and restarts the 7-day window.
  .post('/', strictJsonBody, zValidator('json', inviteBody, validationHook), async (c) => {
    const { email } = c.req.valid('json');
    const { db, mailer, config, userId } = c.var;
    const [member] = await db.select({ id: users.id }).from(users).where(eq(users.email, email));
    if (member) {
      throw new ApiError(409, 'ALREADY_MEMBER', 'Pemilik email ini sudah punya akun aktif di BMKG sehingga tidak perlu diundang lagi.', { field: 'email' });
    }
    const [admin] = await db.select({ name: users.name }).from(users).where(eq(users.id, userId));
    const { raw, row } = await issueInvitation(db, email, userId);
    const emailSent = await sendInvite(mailer, config, row, raw, admin?.name ?? null);
    // `link` lets the admin copy it when mail is down; it is only returned here, to the admin who just created it.
    return c.json({ invitation: toJson(row, admin?.name ?? null), link: inviteLink(config, raw), emailSent }, 201);
  })
  .delete('/:id', strictUrlEncoding, zValidator('param', idParam, validationHook), async (c) => {
    const { id } = c.req.valid('param');
    await c.var.db.transaction(async (tx) => {
      const [row] = await tx.select().from(invitations).where(eq(invitations.id, id)).for('update');
      if (!row) throw new ApiError(404, 'NOT_FOUND', 'Undangan tidak ditemukan.');
      if (row.status === 'accepted') {
        throw new ApiError(409, 'INVITE_ALREADY_USED', 'Undangan ini sudah dipakai, akunnya sudah aktif sehingga tidak bisa dibatalkan.');
      }
      await tx.update(invitations).set({ status: 'revoked' }).where(eq(invitations.id, id));
    });
    return c.body(null, 204);
  });
