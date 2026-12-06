import { eq } from 'drizzle-orm';
import { createMiddleware } from 'hono/factory';
import type { AppEnv } from '../app.ts';
import { users } from '../db/schema.ts';
import { ApiError } from '../lib/http.ts';
import { requireAuth } from './auth.ts';

/** Signed in AND role = admin. The role is read from the database on every call, so a demotion is immediate. */
export const requireAdmin = createMiddleware<AppEnv>(async (c, next) => {
  await requireAuth(c, async () => {
    const [user] = await c.var.db.select({ role: users.role }).from(users).where(eq(users.id, c.var.userId));
    if (user?.role !== 'admin') {
      throw new ApiError(403, 'FORBIDDEN', 'Hanya admin yang bisa mengelola undangan. Minta admin untuk membantu.');
    }
    await next();
  });
});
