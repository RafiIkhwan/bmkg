import { zValidator } from '@hono/zod-validator';
import { and, asc, eq } from 'drizzle-orm';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import { categories } from '../db/schema.ts';
import { ApiError, validationHook, strictUrlEncoding } from '../lib/http.ts';
import { requireAuth } from '../middleware/auth.ts';

const type = z.enum(['income', 'expense'], 'Tipe kategori harus Pemasukan atau Pengeluaran.');
const listQuery = z.object({ type: type.optional() });

// Categories are a system list (9 expense + 5 income) auto-populated from notes/merchants.
// Creating, updating, and deleting are disabled; legacy custom categories remain readable in reports and history.
const managedBySystem = () =>
  new ApiError(403, 'CATEGORY_MANAGED_BY_SYSTEM', 'Kategori dikelola sistem dan terisi otomatis dari catatan transaksimu. Kamu tidak perlu menambah atau mengubahnya.');

export const categoryRoutes = new Hono<AppEnv>()
  .use(requireAuth)
  .get('/', strictUrlEncoding, zValidator('query', listQuery, validationHook), async (c) => {
    const { type } = c.req.valid('query');
    const rows = await c.var.db
      .select()
      .from(categories)
      .where(and(eq(categories.userId, c.var.userId), type ? eq(categories.type, type) : undefined))
      .orderBy(asc(categories.isArchived), asc(categories.type), asc(categories.id));
    return c.json({ categories: rows.map(toJson) });
  })
  .post('/', () => {
    throw managedBySystem();
  })
  .patch('/:id', () => {
    throw managedBySystem();
  })
  .delete('/:id', () => {
    throw managedBySystem();
  });

function toJson(k: typeof categories.$inferSelect) {
  return { id: k.id, name: k.name, type: k.type, icon: k.icon, color: k.color, isDefault: k.isDefault, isArchived: k.isArchived };
}
