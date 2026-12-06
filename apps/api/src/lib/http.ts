import type { Context } from 'hono';
import type { ContentfulStatusCode } from 'hono/utils/http-status';
import { z } from 'zod';

export type ErrorDetail = { field: string; message: string };
export type ErrorExtras = { title?: string; field?: string; actionHint?: string; details?: ErrorDetail[] };

/**
 * Title shown above the message in the app (REVAMP-PLAN §8). The message itself follows
 * "[apa yang terjadi] + [penyebab] + [langkah solusi]"; codes not listed fall back to a neutral title.
 */
const ERROR_TITLES: Record<string, string> = {
  VALIDATION: 'Data belum benar',
  INCOMPLETE: 'Data belum lengkap',
  UNAUTHORIZED: 'Perlu masuk dulu',
  TOKEN_EXPIRED: 'Sesi berakhir',
  SESSION_REVOKED: 'Sesi berakhir',
  SESSION_EXPIRED: 'Sesi berakhir',
  FORBIDDEN: 'Akses ditolak',
  NOT_FOUND: 'Tidak ditemukan',
  INVALID_CREDENTIALS: 'Email atau kata sandi salah',
  WRONG_PASSWORD: 'Kata sandi lama salah',
  EMAIL_TAKEN: 'Email sudah terdaftar',
  ALREADY_MEMBER: 'Email sudah terdaftar',
  EMAIL_NOT_INVITED: 'Email belum diundang',
  INVITE_INVALID: 'Link undangan tidak valid',
  INVITE_EXPIRED: 'Link undangan kedaluwarsa',
  INVITE_ALREADY_USED: 'Akun sudah aktif',
  INVITE_EXHAUSTED: 'Kuota kode undangan habis',
  RESET_TOKEN_INVALID: 'Link reset tidak valid',
  RESET_TOKEN_EXPIRED: 'Link reset kedaluwarsa',
  RESET_TOKEN_USED: 'Link reset sudah dipakai',
  RATE_LIMITED: 'Terlalu banyak percobaan',
  SAME_ACCOUNT: 'Dompet asal & tujuan sama',
  EXCEEDS_FREE_BALANCE: 'Saldo Aman Dipakai tidak cukup',
  EXCEEDS_POCKET: 'Melebihi isi kantong',
  POCKET_NOT_EMPTY: 'Kantong masih berisi dana',
  IN_USE: 'Tidak bisa dihapus',
  ALREADY_PROCESSED: 'Sudah diproses sebelumnya',
  RECEIPT_TOO_LARGE: 'Ukuran foto melebihi 500 KB',
  STORAGE_FULL: 'Penyimpanan foto server penuh',
  CATEGORY_MANAGED_BY_SYSTEM: 'Kategori dikelola sistem',
  INVALID_ACCOUNT: 'Dompet tidak valid',
  INVALID_CATEGORY: 'Kategori tidak valid',
  OUT_OF_RANGE: 'Nominal terlalu besar',
  DUPLICATE: 'Nama sudah dipakai',
  INTERNAL: 'Server sedang bermasalah',
};
const FALLBACK_TITLE = 'Ada yang perlu diperbaiki';

export class ApiError extends Error {
  status: ContentfulStatusCode;
  code: string;
  extras: ErrorExtras;
  headers: Record<string, string>;
  constructor(status: ContentfulStatusCode, code: string, message: string, extras: ErrorExtras = {}, headers: Record<string, string> = {}) {
    super(message);
    this.status = status;
    this.code = code;
    this.extras = extras;
    this.headers = headers;
  }
}

/**
 * Backward-compatible superset of the old `{ error: { code, message } }`:
 * `title` is always present; `field`, `actionHint` and `details` only when they apply.
 */
export const errorBody = (code: string, message: string, extras: ErrorExtras = {}) => ({
  error: {
    code,
    title: extras.title ?? ERROR_TITLES[code] ?? FALLBACK_TITLE,
    message,
    ...(extras.field ? { field: extras.field } : {}),
    ...(extras.actionHint ? { actionHint: extras.actionHint } : {}),
    ...(extras.details?.length ? { details: extras.details } : {}),
  },
});

export function isDuplicateKey(err: unknown): boolean {
  for (let e = err as { code?: string; cause?: unknown } | undefined; e; e = e.cause as typeof e) {
    if (e.code === 'ER_DUP_ENTRY') return true;
  }
  return false;
}

export function onError(err: Error, c: Context) {
  if (err instanceof ApiError) {
    for (const [name, value] of Object.entries(err.headers)) c.header(name, value);
    return c.json(errorBody(err.code, err.message, err.extras), err.status);
  }
  if (isDuplicateKey(err)) {
    return c.json(errorBody('DUPLICATE', 'Nama tersebut sudah dipakai. Pakai nama lain, lalu coba lagi.'), 409);
  }
  console.error(err);
  return c.json(
    errorBody('INTERNAL', 'Server sedang bermasalah. Isianmu aman, coba lagi sebentar lagi.', { actionHint: 'Coba lagi' }),
    500,
  );
}

/** Non-negative Rupiah amount that fits DECIMAL(15,2). Accepts 150000, "150000", "150000.5". */
export const moneySchema = z
  .union([z.number(), z.string()])
  .transform((v) => (typeof v === 'number' ? String(v) : v.trim()))
  .refine((v) => /^\d{1,13}(\.\d{1,2})?$/.test(v), 'Nominal harus angka >= 0 dengan maksimal 2 desimal.');

export const idParam = z.object({ id: z.coerce.number().int().positive() });

type Issue = { message: string; path?: PropertyKey[] };
const fieldOf = (i: Issue) => (i.path ?? []).map(String).join('.');

/** Validation hook for zValidator: turns Zod failures into our error body with HTTP 400, naming the first bad field. */
export function validationHook(result: { success: boolean; error?: { issues: Issue[] } }, c: Context) {
  if (!result.success) {
    const issues = result.error?.issues ?? [];
    const first = issues[0];
    return c.json(
      errorBody('VALIDATION', first?.message ?? 'Data tidak valid.', {
        field: first ? fieldOf(first) || undefined : undefined,
        details: issues.map((i) => ({ field: fieldOf(i), message: i.message })),
      }),
      400,
    );
  }
}
