import { zValidator } from '@hono/zod-validator';
import { and, eq, gt, isNull, ne, sql } from 'drizzle-orm';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import { invitations, inviteCodes, passwordResets, refreshTokens, users } from '../db/schema.ts';
import { ApiError, isDuplicateKey, moneySchema, validationHook, textSchema, strictJsonBody, strictUrlEncoding } from '../lib/http.ts';
import { assertUsable, findInvitation, issueInvitation, sendInvite } from '../lib/invitations.ts';
import { fromCents, toCents } from '../lib/ledger.ts';
import { resetPasswordEmail } from '../lib/mail-templates.ts';
import { DUMMY_HASH, hashPassword, verifyPassword } from '../lib/password.ts';
import { hashToken, looksLikeToken, newOpaqueToken } from '../lib/secure-token.ts';
import { findSession, issueTokens } from '../lib/tokens.ts';
import { createUserWithDefaults } from '../lib/users.ts';
import { requireAuth } from '../middleware/auth.ts';
import { limit } from '../middleware/rate-limit.ts';

const email = textSchema.trim().toLowerCase().pipe(z.email('Format email tidak valid. Periksa penulisannya, mis. nama@email.com.'));
const password = textSchema.min(8, 'Kata sandi minimal 8 karakter.').max(128, 'Kata sandi maksimal 128 karakter.');
const rawToken = textSchema.trim().min(1, 'Token tidak ditemukan.').max(200);

const registerBody = z.object({
  inviteCode: textSchema.trim().min(1, 'Kode undangan wajib diisi.').max(32),
  name: textSchema.trim().min(1, 'Nama wajib diisi.').max(100),
  email,
  password,
});
const loginBody = z.object({ email, password: textSchema.min(1, 'Kata sandi wajib diisi.') });
const refreshBody = z.object({ refreshToken: textSchema.min(1) });
const updateMeBody = z
  .object({
    monthlySavingTarget: moneySchema.nullable().optional(),
    name: textSchema.trim().min(1, 'Nama wajib diisi.').max(100).optional(),
    email: email.optional(),
    currentPassword: textSchema.min(1).optional(),
  })
  .refine(
    (v) => v.monthlySavingTarget !== undefined || v.name !== undefined || v.email !== undefined,
    'Minimal satu perubahan wajib diisi.',
  );
const changePasswordBody = z.object({ oldPassword: textSchema.min(1, 'Kata sandi lama wajib diisi.'), newPassword: password });
const emailBody = z.object({ email });
const tokenQuery = z.object({ token: rawToken });
const acceptInviteBody = z.object({ token: rawToken, name: textSchema.trim().min(1, 'Nama wajib diisi.').max(100), password });
const resetPasswordBody = z.object({ token: rawToken, newPassword: password });

const RESET_TTL_MINUTES = 30;
const RESET_TTL_MS = RESET_TTL_MINUTES * 60 * 1000;
const NEUTRAL_RESET = 'Jika email itu terdaftar, link untuk membuat kata sandi baru sudah kami kirim. Cek kotak masuk dan folder spam.';

const publicUser = (u: typeof users.$inferSelect) => ({ id: u.id, name: u.name, email: u.email, role: u.role });

/** Mail runs after the response: whether the address exists must not show in how long the request takes. */
const inBackground = (job: Promise<unknown>) => void job.catch((err) => console.error('background job failed:', err instanceof Error ? err.message : err));

const resetProblem = (code: 'RESET_TOKEN_INVALID' | 'RESET_TOKEN_EXPIRED' | 'RESET_TOKEN_USED') =>
  ({
    RESET_TOKEN_INVALID: new ApiError(404, code, 'Link reset ini tidak dikenali. Minta link reset baru dari layar Masuk.', { actionHint: 'Kirim link baru' }),
    RESET_TOKEN_EXPIRED: new ApiError(410, code, `Link reset kata sandi hanya berlaku ${RESET_TTL_MINUTES} menit. Minta link reset baru dari layar Masuk.`, {
      actionHint: 'Kirim link baru',
    }),
    RESET_TOKEN_USED: new ApiError(409, code, 'Link ini sudah digunakan untuk mengganti kata sandi. Silakan masuk atau minta link baru.', {
      actionHint: 'Masuk sekarang',
    }),
  })[code];

/** Throws unless the reset token exists, is unused and unexpired. */
function assertResetUsable(row: typeof passwordResets.$inferSelect | undefined, now = new Date()) {
  if (!row) throw resetProblem('RESET_TOKEN_INVALID');
  if (row.usedAt) throw resetProblem('RESET_TOKEN_USED');
  if (row.expiresAt <= now) throw resetProblem('RESET_TOKEN_EXPIRED');
  return row;
}

export const authRoutes = new Hono<AppEnv>()
  // Legacy sign-up with an invite code (kept so existing builds keep working; the v2 app uses email invites).
  .post('/register', strictJsonBody, zValidator('json', registerBody, validationHook), async (c) => {
    limit(c, 'register');
    const body = c.req.valid('json');
    const passwordHash = await hashPassword(body.password);
    const db = c.var.db;
    try {
      const result = await db.transaction(async (tx) => {
        // Lock the invite row so two sign-ups cannot both take the last slot.
        const [invite] = await tx.select().from(inviteCodes).where(eq(inviteCodes.code, body.inviteCode)).for('update');
        if (!invite) throw new ApiError(400, 'INVITE_INVALID', 'Kode undangan tidak ditemukan.');
        if (invite.expiresAt && invite.expiresAt <= new Date()) {
          throw new ApiError(400, 'INVITE_EXPIRED', 'Kode undangan sudah kedaluwarsa.');
        }
        if (invite.usedCount >= invite.maxUses) throw new ApiError(400, 'INVITE_EXHAUSTED', 'Kuota kode undangan sudah habis.');

        await tx.update(inviteCodes).set({ usedCount: sql`${inviteCodes.usedCount} + 1` }).where(eq(inviteCodes.id, invite.id));
        const id = await createUserWithDefaults(tx, { name: body.name, email: body.email, passwordHash });
        const tokens = await issueTokens(tx, id, c.var.jwtSecret);
        return { id, tokens };
      });
      const user = { id: result.id, name: body.name, email: body.email, role: 'user' as const };
      return c.json({ user, ...result.tokens }, 201);
    } catch (err) {
      if (isDuplicateKey(err)) throw new ApiError(409, 'EMAIL_TAKEN', 'Email sudah terdaftar. Silakan masuk.');
      throw err;
    }
  })
  .post('/login', strictJsonBody, zValidator('json', loginBody, validationHook), async (c) => {
    const { email, password } = c.req.valid('json');
    limit(c, 'login', email);
    const db = c.var.db;
    const [user] = await db.select().from(users).where(eq(users.email, email));
    const ok = await verifyPassword(password, user?.passwordHash ?? DUMMY_HASH);
    if (!user || !ok) {
      throw new ApiError(401, 'INVALID_CREDENTIALS', 'Periksa penulisan email dan huruf besar/kecil kata sandi kamu, lalu coba lagi.', {
        actionHint: 'Lupa kata sandi?',
      });
    }
    const tokens = await issueTokens(db, user.id, c.var.jwtSecret);
    return c.json({ user: publicUser(user), ...tokens });
  })
  // Email-first entry (SCR-01 step 1): only a coarse status, never a name or anything else about the owner.
  .post('/check-email', strictJsonBody, zValidator('json', emailBody, validationHook), async (c) => {
    const { email } = c.req.valid('json');
    limit(c, 'checkEmail', email);
    const db = c.var.db;
    const [user] = await db.select({ id: users.id }).from(users).where(eq(users.email, email));
    if (user) return c.json({ status: 'active' as const });
    const [invite] = await db.select({ status: invitations.status }).from(invitations).where(eq(invitations.email, email));
    return c.json({ status: invite?.status === 'pending' ? ('invited' as const) : ('not_invited' as const) });
  })
  // READ-ONLY on purpose: mail scanners and link previews open GET links, so nothing is consumed here.
  .get('/invites/verify', strictUrlEncoding, zValidator('query', tokenQuery, validationHook), async (c) => {
    limit(c, 'inviteVerify');
    const { token } = c.req.valid('query');
    const invite = assertUsable(looksLikeToken(token) ? await findInvitation(c.var.db, token) : undefined);
    let invitedByName: string | null = null;
    if (invite.invitedBy) {
      const [inviter] = await c.var.db.select({ name: users.name }).from(users).where(eq(users.id, invite.invitedBy));
      invitedByName = inviter?.name ?? null;
    }
    return c.json({ valid: true, email: invite.email, invitedByName });
  })
  // The only place an invitation is consumed: atomically, in the same transaction that creates the account.
  .post('/accept-invite', strictJsonBody, zValidator('json', acceptInviteBody, validationHook), async (c) => {
    limit(c, 'acceptInvite');
    const body = c.req.valid('json');
    if (!looksLikeToken(body.token)) assertUsable(undefined);
    const passwordHash = await hashPassword(body.password);
    const db = c.var.db;
    try {
      const result = await db.transaction(async (tx) => {
        const [row] = await tx.select().from(invitations).where(eq(invitations.tokenHash, hashToken(body.token))).for('update');
        const invite = assertUsable(row);
        const [member] = await tx.select({ id: users.id }).from(users).where(eq(users.email, invite.email));
        if (member) throw new ApiError(409, 'ALREADY_MEMBER', 'Email ini sudah punya akun aktif. Silakan masuk dengan kata sandimu.', { actionHint: 'Masuk sekarang' });
        const id = await createUserWithDefaults(tx, { name: body.name, email: invite.email, passwordHash });
        await tx.update(invitations).set({ status: 'accepted', acceptedAt: new Date() }).where(eq(invitations.id, invite.id));
        return { id, email: invite.email, tokens: await issueTokens(tx, id, c.var.jwtSecret) };
      });
      const user = { id: result.id, name: body.name, email: result.email, role: 'user' as const };
      return c.json({ user, ...result.tokens }, 201);
    } catch (err) {
      if (isDuplicateKey(err)) throw new ApiError(409, 'ALREADY_MEMBER', 'Email ini sudah punya akun aktif. Silakan masuk dengan kata sandimu.');
      throw err;
    }
  })
  // "Kirim Ulang Link" for someone who typed an invited email: always the same answer, rotates only a live invite.
  .post('/invites/resend', strictJsonBody, zValidator('json', emailBody, validationHook), async (c) => {
    const { email } = c.req.valid('json');
    limit(c, 'inviteResend', email);
    const { db, mailer, config } = c.var;
    const [member] = await db.select({ id: users.id }).from(users).where(eq(users.email, email));
    const [existing] = await db.select().from(invitations).where(eq(invitations.email, email));
    if (!member && existing?.status === 'pending') {
      const { raw, row } = await issueInvitation(db, email, existing.invitedBy);
      let invitedByName: string | null = null;
      if (existing.invitedBy) {
        const [inviter] = await db.select({ name: users.name }).from(users).where(eq(users.id, existing.invitedBy));
        invitedByName = inviter?.name ?? null;
      }
      inBackground(sendInvite(mailer, config, row, raw, invitedByName));
    }
    return c.json({ ok: true });
  })
  .post('/forgot-password', strictJsonBody, zValidator('json', emailBody, validationHook), async (c) => {
    const { email } = c.req.valid('json');
    limit(c, 'forgotPassword', email);
    const { db, mailer, config } = c.var;
    const [user] = await db.select({ id: users.id }).from(users).where(eq(users.email, email));
    if (user) {
      const { raw, hash } = newOpaqueToken();
      await db.transaction(async (tx) => {
        const now = new Date();
        // Only the newest link works: older unused ones are cut off.
        await tx
          .update(passwordResets)
          .set({ expiresAt: new Date(now.getTime() - 2000) }) // DATETIME rounds to whole seconds: back-date clearly
          .where(and(eq(passwordResets.userId, user.id), isNull(passwordResets.usedAt), gt(passwordResets.expiresAt, now)));
        await tx.insert(passwordResets).values({ userId: user.id, tokenHash: hash, expiresAt: new Date(now.getTime() + RESET_TTL_MS) });
      });
      const link = `${config.appBaseUrl}/reset-password/${raw}`;
      inBackground(mailer.send(resetPasswordEmail(email, { link, expiresInMinutes: RESET_TTL_MINUTES })));
    }
    return c.json({ ok: true, message: NEUTRAL_RESET });
  })
  .get('/reset-password/verify', strictUrlEncoding, zValidator('query', tokenQuery, validationHook), async (c) => {
    limit(c, 'resetVerify');
    const { token } = c.req.valid('query');
    const [row] = looksLikeToken(token)
      ? await c.var.db.select().from(passwordResets).where(eq(passwordResets.tokenHash, hashToken(token)))
      : [];
    const usable = assertResetUsable(row);
    return c.json({ valid: true, expiresAt: usable.expiresAt.toISOString() });
  })
  .post('/reset-password', strictJsonBody, zValidator('json', resetPasswordBody, validationHook), async (c) => {
    limit(c, 'resetPassword');
    const { token, newPassword } = c.req.valid('json');
    if (!looksLikeToken(token)) throw resetProblem('RESET_TOKEN_INVALID');
    const passwordHash = await hashPassword(newPassword);
    const db = c.var.db;
    const result = await db.transaction(async (tx) => {
      const [row] = await tx.select().from(passwordResets).where(eq(passwordResets.tokenHash, hashToken(token))).for('update');
      const reset = assertResetUsable(row);
      const now = new Date();
      await tx.update(passwordResets).set({ usedAt: now }).where(eq(passwordResets.id, reset.id));
      await tx.update(users).set({ passwordHash }).where(eq(users.id, reset.userId));
      // Every device is signed out; the caller gets a fresh session below.
      await tx.update(refreshTokens).set({ revokedAt: now }).where(and(eq(refreshTokens.userId, reset.userId), isNull(refreshTokens.revokedAt)));
      const [user] = await tx.select().from(users).where(eq(users.id, reset.userId));
      return { user, tokens: await issueTokens(tx, reset.userId, c.var.jwtSecret) };
    });
    return c.json({ user: publicUser(result.user), ...result.tokens });
  })
  .post('/refresh', strictJsonBody, zValidator('json', refreshBody, validationHook), async (c) => {
    const db = c.var.db;
    const session = await findSession(db, c.req.valid('json').refreshToken);
    if (!session) throw new ApiError(401, 'SESSION_EXPIRED', 'Sesi berakhir. Silakan masuk lagi.');
    // Rotate: the old refresh token is single-use.
    const refreshed = await db.transaction(async (tx) => {
      await tx.update(refreshTokens).set({ revokedAt: new Date() }).where(eq(refreshTokens.id, session.id));
      const [user] = await tx.select().from(users).where(eq(users.id, session.userId));
      if (!user) throw new ApiError(401, 'SESSION_EXPIRED', 'Sesi berakhir. Silakan masuk lagi.');
      return { user: publicUser(user), tokens: await issueTokens(tx, session.userId, c.var.jwtSecret) };
    });
    return c.json({ user: refreshed.user, ...refreshed.tokens });
  })
  .post('/logout', strictJsonBody, zValidator('json', refreshBody, validationHook), async (c) => {
    const db = c.var.db;
    const session = await findSession(db, c.req.valid('json').refreshToken);
    if (session) await db.update(refreshTokens).set({ revokedAt: new Date() }).where(eq(refreshTokens.id, session.id));
    return c.body(null, 204);
  })
  .get('/me', requireAuth, async (c) => {
    const [user] = await c.var.db.select().from(users).where(eq(users.id, c.var.userId));
    if (!user) throw new ApiError(401, 'UNAUTHORIZED', 'Sesi tidak valid. Silakan masuk lagi.');
    return c.json({ user: publicUser(user) });
  })
  // FR-004 & profile edits: updates monthly saving target, name, or email (email change verifies currentPassword).
  .patch('/me', requireAuth, strictJsonBody, zValidator('json', updateMeBody, validationHook), async (c) => {
    const { monthlySavingTarget, name, email: nextEmail, currentPassword } = c.req.valid('json');
    const db = c.var.db;
    const [current] = await db.select().from(users).where(eq(users.id, c.var.userId));
    if (!current) throw new ApiError(401, 'UNAUTHORIZED', 'Sesi tidak valid. Silakan masuk lagi.');

    const patch: Partial<typeof users.$inferInsert> = {};
    if (monthlySavingTarget !== undefined) patch.monthlySavingTarget = monthlySavingTarget;
    if (name !== undefined) patch.name = name;
    if (nextEmail !== undefined && nextEmail !== current.email) {
      if (!currentPassword || !(await verifyPassword(currentPassword, current.passwordHash))) {
        throw new ApiError(400, 'WRONG_PASSWORD', 'Kata sandi saat ini tidak cocok. Periksa lagi sebelum mengganti email.', {
          field: 'currentPassword',
        });
      }
      patch.email = nextEmail;
    }

    if (Object.keys(patch).length > 0) {
      try {
        await db.update(users).set(patch).where(eq(users.id, current.id));
      } catch (err) {
        if (isDuplicateKey(err)) {
          throw new ApiError(409, 'EMAIL_TAKEN', 'Email ini sudah dipakai akun lain. Gunakan alamat email yang berbeda.', {
            field: 'email',
          });
        }
        throw err;
      }
    }

    const [updated] = await db.select().from(users).where(eq(users.id, current.id));
    return c.json({
      user: publicUser(updated),
      monthlySavingTarget: updated.monthlySavingTarget === null ? null : fromCents(toCents(updated.monthlySavingTarget)),
    });
  })
  .post('/change-password', requireAuth, strictJsonBody, zValidator('json', changePasswordBody, validationHook), async (c) => {
    const { oldPassword, newPassword } = c.req.valid('json');
    const db = c.var.db;
    const [user] = await db.select().from(users).where(eq(users.id, c.var.userId));
    if (!user || !(await verifyPassword(oldPassword, user.passwordHash))) {
      throw new ApiError(400, 'WRONG_PASSWORD', 'Kata sandi lama tidak cocok. Periksa lagi penulisannya, lalu coba lagi.', { field: 'oldPassword' });
    }
    const passwordHash = await hashPassword(newPassword);
    await db.transaction(async (tx) => {
      await tx.update(users).set({ passwordHash }).where(eq(users.id, user.id));
      // Sign out every other device; this device keeps its session.
      await tx
        .update(refreshTokens)
        .set({ revokedAt: new Date() })
        .where(and(eq(refreshTokens.userId, user.id), ne(refreshTokens.id, c.var.sessionId), isNull(refreshTokens.revokedAt)));
    });
    return c.body(null, 204);
  });
