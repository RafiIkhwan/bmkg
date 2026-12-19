import { and, eq, isNull } from 'drizzle-orm';
import { createMiddleware } from 'hono/factory';
import { verify } from 'hono/jwt';
import type { AppEnv } from '../app.ts';
import { refreshTokens } from '../db/schema.ts';
import { ApiError } from '../lib/http.ts';

/** Verifies the bearer token and that its session was not revoked (logout / password change). */
export const requireAuth = createMiddleware<AppEnv>(async (c, next) => {
  const header = c.req.header('Authorization');
  const token = header?.startsWith('Bearer ') ? header.slice(7) : undefined;
  if (!token) throw new ApiError(401, 'UNAUTHORIZED', 'Silakan masuk terlebih dahulu.');

  let payload: { sub: number; sid: number };
  try {
    payload = (await verify(token, c.var.jwtSecret, 'HS256')) as typeof payload;
  } catch {
    throw new ApiError(401, 'TOKEN_EXPIRED', 'Sesi berakhir. Silakan masuk lagi.');
  }

  const [session] = await c.var.db
    .select({ id: refreshTokens.id })
    .from(refreshTokens)
    .where(and(eq(refreshTokens.id, payload.sid), eq(refreshTokens.userId, payload.sub), isNull(refreshTokens.revokedAt)));
  if (!session) throw new ApiError(401, 'SESSION_REVOKED', 'Sesi berakhir. Silakan masuk lagi.');

  c.set('userId', payload.sub);
  c.set('sessionId', payload.sid);
  await next();
});
