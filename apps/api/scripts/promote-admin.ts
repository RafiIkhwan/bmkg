// Admin CLI: npm run admin:promote -- <email>
// Makes an existing account an admin (the first admin is the VM owner), without hand-written SQL.
import { eq } from 'drizzle-orm';
import { createDb } from '../src/db/client.ts';
import { users } from '../src/db/schema.ts';

const url = process.env.DATABASE_URL;
if (!url) throw new Error('DATABASE_URL is not set');
const email = process.argv[2]?.trim().toLowerCase();
if (!email) throw new Error('Usage: npm run admin:promote -- <email>');

const { db, pool } = createDb(url);
try {
  const [user] = await db.select({ id: users.id, role: users.role }).from(users).where(eq(users.email, email));
  if (!user) throw new Error(`Tidak ada akun dengan email ${email}.`);
  if (user.role === 'admin') {
    console.log(`${email} sudah admin.`);
  } else {
    await db.update(users).set({ role: 'admin' }).where(eq(users.id, user.id));
    console.log(`${email} sekarang admin.`);
  }
} finally {
  await pool.end();
}
