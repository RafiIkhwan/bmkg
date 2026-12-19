import { eq } from 'drizzle-orm';
import type { AppConfig } from '../app.ts';
import type { Db, Tx } from '../db/client.ts';
import { invitations } from '../db/schema.ts';
import { inviteEmail } from './mail-templates.ts';
import type { Mailer } from './mailer.ts';
import { ApiError } from './http.ts';
import { hashToken, newOpaqueToken } from './secure-token.ts';

export const INVITE_TTL_DAYS = 7;
const INVITE_TTL_MS = INVITE_TTL_DAYS * 24 * 60 * 60 * 1000;

export type Invitation = typeof invitations.$inferSelect;
/** What the admin sees: a pending invite past its date is `expired`. */
export type InviteState = 'pending' | 'expired' | 'accepted' | 'revoked';

export const stateOf = (row: Invitation, now = new Date()): InviteState =>
  row.status === 'pending' ? (row.expiresAt <= now ? 'expired' : 'pending') : row.status;

export const inviteLink = (config: AppConfig, rawToken: string) => `${config.appBaseUrl}/invite/${rawToken}`;

/**
 * Creates the invitation for [email], or rotates it: one row per email, so inviting again replaces the
 * token, restores `pending` and restarts the 7-day window. Callers check "already a member" first.
 */
export async function issueInvitation(db: Db | Tx, email: string, invitedBy: number | null) {
  const { raw, hash } = newOpaqueToken();
  const expiresAt = new Date(Date.now() + INVITE_TTL_MS);
  await db
    .insert(invitations)
    .values({ email, tokenHash: hash, invitedBy, expiresAt })
    .onDuplicateKeyUpdate({ set: { tokenHash: hash, invitedBy, status: 'pending', expiresAt, acceptedAt: null } });
  const [row] = await db.select().from(invitations).where(eq(invitations.email, email));
  return { raw, row };
}

/** Read-only lookup. GET endpoints must never consume a token: mail scanners prefetch links. */
export async function findInvitation(db: Db | Tx, rawToken: string) {
  const [row] = await db.select().from(invitations).where(eq(invitations.tokenHash, hashToken(rawToken)));
  return row;
}

/** Throws the error the app shows for an unusable invitation; returns the row when it can still be accepted. */
export function assertUsable(row: Invitation | undefined, now = new Date()): Invitation {
  if (!row || row.status === 'revoked') {
    throw new ApiError(404, 'INVITE_INVALID', 'Link undangan ini tidak dikenali. Minta admin mengirim undangan baru, atau cek kembali emailmu.');
  }
  if (row.status === 'accepted') {
    throw new ApiError(409, 'INVITE_ALREADY_USED', 'Undangan ini sudah pernah dipakai. Silakan langsung masuk dengan email dan kata sandimu.', {
      actionHint: 'Masuk sekarang',
    });
  }
  if (row.expiresAt <= now) {
    throw new ApiError(
      410,
      'INVITE_EXPIRED',
      `Undangan berlaku ${INVITE_TTL_DAYS} hari dan sudah habis masa berlakunya. Minta admin kirim ulang undangan.`,
    );
  }
  return row;
}

/** Sends the invite mail. Never throws: the caller learns from the boolean and the token never reaches the log. */
export async function sendInvite(
  mailer: Mailer,
  config: AppConfig,
  row: Invitation,
  rawToken: string,
  invitedByName: string | null,
): Promise<boolean> {
  try {
    await mailer.send(inviteEmail(row.email, { link: inviteLink(config, rawToken), invitedByName, expiresInDays: INVITE_TTL_DAYS }));
    return true;
  } catch (err) {
    console.error(`invite mail to invitation #${row.id} failed:`, err instanceof Error ? err.message : err);
    return false;
  }
}
