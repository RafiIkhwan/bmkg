import { createHash, randomBytes } from 'node:crypto';
import { and, eq, gt, isNull } from 'drizzle-orm';
import { sign } from 'hono/jwt';
import type { Db, Tx } from '../db/client.ts';
import { refreshTokens } from '../db/schema.ts';

export const ACCESS_TTL_SECONDS = 15 * 60;
const REFRESH_TTL_MS = 30 * 24 * 60 * 60 * 1000;

const sha256 = (s: string) => createHash('sha256').update(s).digest('hex');

/** Creates a session (refresh token row) and returns the token pair. `sid` ties the access token to it. */
export async function issueTokens(db: Db | Tx, userId: number, jwtSecret: string) {
  const refreshToken = randomBytes(32).toString('base64url');
  const [row] = await db
    .insert(refreshTokens)
    .values({ userId, tokenHash: sha256(refreshToken), expiresAt: new Date(Date.now() + REFRESH_TTL_MS) })
    .$returningId();
  const exp = Math.floor(Date.now() / 1000) + ACCESS_TTL_SECONDS;
  const accessToken = await sign({ sub: userId, sid: row.id, exp }, jwtSecret, 'HS256');
  return { accessToken, refreshToken, expiresIn: ACCESS_TTL_SECONDS };
}

/** Finds a live (not revoked, not expired) session for a raw refresh token. */
export async function findSession(db: Db, refreshToken: string) {
  const [row] = await db
    .select()
    .from(refreshTokens)
    .where(
      and(
        eq(refreshTokens.tokenHash, sha256(refreshToken)),
        isNull(refreshTokens.revokedAt),
        gt(refreshTokens.expiresAt, new Date()),
      ),
    );
  return row;
}
