import { createHash, randomBytes } from 'node:crypto';

export const hashToken = (raw: string) => createHash('sha256').update(raw).digest('hex');

/** 32 random bytes as base64url. Only the sha256 is stored; the raw token lives in one email and one link. */
export function newOpaqueToken() {
  const raw = randomBytes(32).toString('base64url');
  return { raw, hash: hashToken(raw) };
}

/** 32 bytes in base64url are exactly 43 characters; anything else cannot be one of ours. */
export const looksLikeToken = (s: string) => /^[A-Za-z0-9_-]{43}$/.test(s);
