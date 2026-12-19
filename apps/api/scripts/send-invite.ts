// Admin CLI: npm run invite:send -- <email> [adminEmail]
// Creates (or rotates) the email invitation and sends the Magic Link. Pass the inviting admin's email to
// show their name in the mail. Run it where DATABASE_URL and the MAIL_* variables are set.
import { eq } from 'drizzle-orm';
import { appConfigFrom, loadEnv, mailerFromEnv } from '../src/config.ts';
import { createDb } from '../src/db/client.ts';
import { users } from '../src/db/schema.ts';
import { inviteLink, issueInvitation, sendInvite } from '../src/lib/invitations.ts';

const email = process.argv[2]?.trim().toLowerCase();
const adminEmail = process.argv[3]?.trim().toLowerCase();
if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw new Error('Usage: npm run invite:send -- <email> [adminEmail]');

const env = loadEnv();
const config = appConfigFrom(env);
const { db, pool } = createDb(env.DATABASE_URL);
try {
  const [member] = await db.select({ id: users.id }).from(users).where(eq(users.email, email));
  if (member) throw new Error(`${email} sudah punya akun aktif, tidak perlu diundang lagi.`);

  const [admin] = adminEmail ? await db.select({ id: users.id, name: users.name }).from(users).where(eq(users.email, adminEmail)) : [];
  if (adminEmail && !admin) throw new Error(`Admin ${adminEmail} tidak ditemukan.`);

  const { raw, row } = await issueInvitation(db, email, admin?.id ?? null);
  const sent = await sendInvite(mailerFromEnv(env), config, row, raw, admin?.name ?? null);
  console.log(`${sent ? 'Undangan terkirim ke' : 'Email GAGAL terkirim ke'} ${email}. Berlaku sampai ${row.expiresAt.toISOString()}.`);
  if (!sent || env.MAIL_PROVIDER === 'console') console.log(`Link undangan: ${inviteLink(config, raw)}`);
  if (!sent) process.exitCode = 1;
} finally {
  await pool.end();
}
