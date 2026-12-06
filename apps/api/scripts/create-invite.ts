// Admin CLI: npm run invite:create -- [maxUses=1] [validDays=30]
import { randomBytes } from 'node:crypto';
import { createDb } from '../src/db/client.ts';
import { inviteCodes } from '../src/db/schema.ts';

const url = process.env.DATABASE_URL;
if (!url) throw new Error('DATABASE_URL is not set');

const maxUses = Number(process.argv[2] ?? 1);
const validDays = Number(process.argv[3] ?? 30);
if (!Number.isInteger(maxUses) || maxUses < 1 || !Number.isInteger(validDays) || validDays < 1) {
  throw new Error('Usage: npm run invite:create -- <maxUses >= 1> <validDays >= 1>');
}

// Unambiguous alphabet (no 0/O/1/I) so codes are easy to read out loud.
const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const code = 'BMKG-' + Array.from(randomBytes(6), (b) => ALPHABET[b % ALPHABET.length]).join('');
const expiresAt = new Date(Date.now() + validDays * 24 * 60 * 60 * 1000);

const { db, pool } = createDb(url);
await db.insert(inviteCodes).values({ code, maxUses, expiresAt });
await pool.end();
console.log(`Invite code: ${code} (max ${maxUses} uses, expires ${expiresAt.toISOString()})`);
