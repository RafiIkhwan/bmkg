import { eq } from 'drizzle-orm';
import type { Db } from '../db/client.ts';
import { users } from '../db/schema.ts';
import { hashPassword } from './password.ts';
import { createUserWithDefaults } from './users.ts';

export type AdminBootstrapConfig = {
  ADMIN_EMAIL?: string;
  ADMIN_PASSWORD?: string;
  ADMIN_NAME: string;
};

export type BootstrapAdminResult = 'skipped' | 'already_exists' | 'created' | 'promoted';

/**
 * Provisions a single initial admin account from environment configuration on first startup.
 * Once an admin account exists in the database, subsequent startups leave it untouched so edits
 * made through the system (name, email, password) persist across restarts.
 */
export async function ensureInitialAdmin(db: Db, env: AdminBootstrapConfig): Promise<BootstrapAdminResult> {
  if (!env.ADMIN_EMAIL || !env.ADMIN_PASSWORD) return 'skipped';

  const passwordHash = await hashPassword(env.ADMIN_PASSWORD);

  return db.transaction(async (tx) => {
    const [existingAdmin] = await tx.select({ id: users.id }).from(users).where(eq(users.role, 'admin')).limit(1);
    if (existingAdmin) return 'already_exists';

    const [existingUser] = await tx.select({ id: users.id }).from(users).where(eq(users.email, env.ADMIN_EMAIL!)).limit(1);
    if (existingUser) {
      await tx.update(users).set({ role: 'admin', name: env.ADMIN_NAME, passwordHash }).where(eq(users.id, existingUser.id));
      return 'promoted';
    }

    await createUserWithDefaults(tx, {
      name: env.ADMIN_NAME,
      email: env.ADMIN_EMAIL!,
      passwordHash,
      role: 'admin',
    });
    return 'created';
  });
}
