import { ApiError } from '../lib/http.ts';

/** Sliding window: at most `max` hits per `windowMs` for one key. */
export type RateRule = { windowMs: number; max: number };

export interface Limiter {
  /** Records a hit and throws HTTP 429 (with Retry-After) once the key is over its rule. */
  consume(bucket: string, key: string, rule: RateRule): void;
}

const MINUTE = 60_000;
const WINDOW = 15 * MINUTE;

/** Per-IP and per-email rules for every auth, invite and reset endpoint. */
export const RULES = {
  login: { ip: { windowMs: WINDOW, max: 30 }, email: { windowMs: WINDOW, max: 10 } },
  register: { ip: { windowMs: WINDOW, max: 20 } },
  checkEmail: { ip: { windowMs: WINDOW, max: 30 }, email: { windowMs: WINDOW, max: 10 } },
  inviteVerify: { ip: { windowMs: WINDOW, max: 60 } },
  acceptInvite: { ip: { windowMs: WINDOW, max: 10 } },
  inviteResend: { ip: { windowMs: WINDOW, max: 10 }, email: { windowMs: WINDOW, max: 3 } },
  forgotPassword: { ip: { windowMs: WINDOW, max: 10 }, email: { windowMs: WINDOW, max: 3 } },
  resetVerify: { ip: { windowMs: WINDOW, max: 60 } },
  resetPassword: { ip: { windowMs: WINDOW, max: 20 } },
  web: { ip: { windowMs: WINDOW, max: 120 } },
  appVersion: { ip: { windowMs: WINDOW, max: 60 } },
} as const satisfies Record<string, Record<string, RateRule>>;

/** In-memory (one API process on the VM). `enabled: false` is for tests that are not about limits. */
export function createLimiter(opts: { enabled?: boolean; now?: () => number } = {}): Limiter {
  const enabled = opts.enabled ?? true;
  const now = opts.now ?? Date.now;
  const hits = new Map<string, { stamps: number[]; windowMs: number }>();
  let lastSweep = now();

  return {
    consume(bucket, key, rule) {
      if (!enabled) return;
      const t = now();
      // Drop keys that went quiet so the map cannot grow without bound.
      if (t - lastSweep > 5 * MINUTE) {
        lastSweep = t;
        for (const [k, v] of hits) if (v.stamps.every((s) => s <= t - v.windowMs)) hits.delete(k);
      }
      const id = `${bucket}|${key}`;
      const entry = hits.get(id) ?? { stamps: [], windowMs: rule.windowMs };
      entry.stamps = entry.stamps.filter((s) => s > t - rule.windowMs);
      if (entry.stamps.length >= rule.max) {
        hits.set(id, entry);
        const retryAfter = Math.max(1, Math.ceil((entry.stamps[0] + rule.windowMs - t) / 1000));
        const minutes = Math.ceil(retryAfter / 60);
        throw new ApiError(
          429,
          'RATE_LIMITED',
          `Terlalu banyak percobaan. Demi keamanan akunmu, tunggu ${minutes} menit sebelum mencoba lagi.`,
          { actionHint: 'Coba lagi nanti' },
          { 'Retry-After': String(retryAfter) },
        );
      }
      entry.stamps.push(t);
      hits.set(id, entry);
    },
  };
}

/**
 * The API sits behind our own NGINX, which appends the real peer address to X-Forwarded-For.
 * A client can prepend fake hops, so the LAST entry is the one we trust.
 */
export function clientIp(c: Pick<LimitContext, 'req'>): string {
  const forwarded = c.req.header('x-forwarded-for');
  const last = forwarded?.split(',').at(-1)?.trim();
  return last || c.req.header('x-real-ip') || 'unknown';
}

/** The slice of a Hono context the limiter needs, so every route's own Context type fits. */
export type LimitContext = { req: { header(name: string): string | undefined }; var: { limiter: Limiter } };

/** Applies every rule of an endpoint: per IP always, per email when the request names one. */
export function limit(c: LimitContext, name: keyof typeof RULES, email?: string) {
  const rules: Record<string, RateRule> = RULES[name];
  const limiter = c.var.limiter;
  if (rules.ip) limiter.consume(`${name}:ip`, clientIp(c), rules.ip);
  if (rules.email && email) limiter.consume(`${name}:email`, email, rules.email);
}
