import type { Tx } from '../db/client.ts';
import { categories, users } from '../db/schema.ts';
import { DEFAULT_CATEGORIES } from '../defaults.ts';

/** A new member always starts with the 14 system categories. Runs inside the caller's transaction. */
export async function createUserWithDefaults(
  tx: Tx,
  u: { name: string; email: string; passwordHash: string; role?: 'user' | 'admin' },
): Promise<number> {
  const [{ id }] = await tx.insert(users).values(u).$returningId();
  await tx.insert(categories).values(DEFAULT_CATEGORIES.map((d) => ({ ...d, userId: id, isDefault: true })));
  return id;
}
