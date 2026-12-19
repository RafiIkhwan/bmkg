import type { Context } from 'hono';
import { createMiddleware } from 'hono/factory';
import { HTTPException } from 'hono/http-exception';
import type { ContentfulStatusCode } from 'hono/utils/http-status';
import { z } from 'zod';

/** Spec 3.4 messages, shared by every ingress so malformed input always reads the same. */
export const MALFORMED_DATA_MESSAGE = 'Format data tidak valid. Periksa isianmu, lalu coba lagi.';
export const INVALID_TEXT_MESSAGE = 'Teks mengandung karakter yang tidak valid. Hapus karakter itu, lalu coba lagi.';

export type ErrorDetail = { field: string; message: string };

/** Truncates to `max` UTF-16 units without leaving a lone high surrogate at the cut. */
export function truncateNote(text: string, max = 255): string {
  const cut = text.slice(0, max);
  return /[\uD800-\uDBFF]$/.test(cut) ? cut.slice(0, -1) : cut;
}
export type ErrorExtras = { title?: string; field?: string; actionHint?: string; details?: ErrorDetail[] };

/**
 * Title shown above the message in the app. The message itself follows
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
  KIND_IMMUTABLE: 'Jenis tidak bisa diubah',
  EXCEEDS_ACCOUNT_FREE_BALANCE: 'Saldo bebas dompet tidak cukup',
  ACCOUNT_HAS_ALLOCATIONS: 'Dompet masih menyimpan alokasi',
  GOAL_LOCKED: 'Goal sudah dicairkan',
  INSUFFICIENT_BALANCE: 'Saldo dompet tidak cukup',
  INVALID_POCKET: 'Kantong tidak valid',
  POCKET_INACTIVE: 'Kantong tidak aktif',
  APP_VERSION_NOT_CONFIGURED: 'Info update belum tersedia',
  PAYLOAD_TOO_LARGE: 'Data terlalu besar',
  ALLOCATION_CONFLICT: 'Alokasi perlu diperiksa',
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
  if (err instanceof HTTPException) {
    // Framework-raised errors keep their status in our error shape instead of becoming
    // 500: bodyLimit overflow is 413, malformed JSON from the validator is 400.
    if (err.status === 413) {
      return c.json(errorBody('PAYLOAD_TOO_LARGE', 'Data yang dikirim terlalu besar. Kurangi isinya, lalu coba lagi.'), 413);
    }
    if (err.status === 400) {
      return c.json(errorBody('VALIDATION', MALFORMED_DATA_MESSAGE), 400);
    }
    return c.json(errorBody('INTERNAL', 'Server sedang bermasalah. Isianmu aman, coba lagi sebentar lagi.', { actionHint: 'Coba lagi' }), err.status);
  }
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

/** Shared body for an oversized request, so every body limit answers the same 413 shape. */
export const payloadTooLargeBody = () =>
  errorBody('PAYLOAD_TOO_LARGE', 'Data yang dikirim terlalu besar. Kurangi isinya, lalu coba lagi.');

/**
 * Text input that must be well-formed Unicode. A lone surrogate (e.g. JSON "\ud800") has
 * no UTF-8 encoding; MySQL utf8mb4 would silently store U+FFFD instead, corrupting the
 * value. Reject it at validation on every stored text field, consistently.
 */
export const textSchema = z.string().refine((v) => v.isWellFormed(), INVALID_TEXT_MESSAGE);

/** Non-negative Rupiah amount that fits DECIMAL(15,2). Accepts 150000, "150000", "150000.5". */
export const moneySchema = z
  .union([z.number(), z.string()])
  .transform((v) => (typeof v === 'number' ? String(v) : v.trim()))
  .refine((v) => /^\d{1,13}(\.\d{1,2})?$/.test(v), 'Nominal harus angka >= 0 dengan maksimal 2 desimal.');

export const idParam = z.object({ id: z.coerce.number().int().positive() });

type Issue = { message: string; path?: PropertyKey[] };
const fieldOf = (i: Issue) => (i.path ?? []).map(String).join('.');

// Zod's built-in messages are English ("Invalid input: expected string, received number",
// "Too small: ..."). Fields without a custom Indonesian message (wrong type, missing,
// out of bounds) must still answer in Bahasa Indonesia, so defaults are mapped to the
// spec message; every custom message in this codebase is Indonesian and passes through.
const ZOD_DEFAULT_MESSAGE = /^(Invalid|Too small|Too big|Unrecognized)\b/;
export const userValidationMessage = (message: string) =>
  ZOD_DEFAULT_MESSAGE.test(message) ? MALFORMED_DATA_MESSAGE : message;

/** The VALIDATION ApiError for a set of Zod issues: first field named, every problem listed. */
export function validationApiError(issues: Issue[]): ApiError {
  const first = issues[0];
  return new ApiError(400, 'VALIDATION', first ? userValidationMessage(first.message) : MALFORMED_DATA_MESSAGE, {
    field: first ? fieldOf(first) || undefined : undefined,
    details: issues.map((i) => ({ field: fieldOf(i), message: userValidationMessage(i.message) })),
  });
}

/** Validation hook for zValidator: turns Zod failures into our error body with HTTP 400, naming the first bad field. */
export function validationHook(result: { success: boolean; error?: { issues: Issue[] } }, c: Context) {
  if (!result.success) {
    const err = validationApiError(result.error?.issues ?? []);
    return c.json(errorBody(err.code, err.message, err.extras), 400);
  }
}

const utf8Strict = new TextDecoder('utf-8', { fatal: true });
const utf8Lossy = new TextDecoder('utf-8');

/** Strict UTF-8 decode: null when the bytes are not valid UTF-8 (never a silent U+FFFD). */
export function decodeUtf8Strict(bytes: Uint8Array): string | null {
  try {
    return utf8Strict.decode(bytes);
  } catch {
    return null;
  }
}

/** First field path whose string (or key) contains U+FFFD after a lossy decode, for error reporting. */
function firstReplacementField(value: unknown, path: string[] = []): string | undefined {
  if (typeof value === 'string') return value.includes('\uFFFD') ? path.join('.') || undefined : undefined;
  if (Array.isArray(value)) {
    for (let i = 0; i < value.length; i++) {
      const found = firstReplacementField(value[i], [...path, String(i)]);
      if (found) return found;
    }
  } else if (value && typeof value === 'object') {
    for (const [key, v] of Object.entries(value)) {
      if (key.includes('\uFFFD')) return [...path, key].join('.');
      const found = firstReplacementField(v, [...path, key]);
      if (found) return found;
    }
  }
  return undefined;
}

const malformedData = () => new ApiError(400, 'VALIDATION', MALFORMED_DATA_MESSAGE);
const invalidText = (field?: string) =>
  new ApiError(400, 'VALIDATION', INVALID_TEXT_MESSAGE, field ? { field } : {});

/**
 * Reads the request body as one JSON object, fail-closed on every malformed class:
 * non-UTF-8 charset, raw bytes that are not valid UTF-8 (which fetch would otherwise
 * lossy-decode to U+FFFD and store), broken JSON syntax, and a top-level value that is
 * not an object (null, array, scalar). Reads a clone, so the original body stays
 * available for the zod validator that runs after strictJsonBody.
 */
export async function readStrictJsonObject(
  c: Context,
  opts: { allowEmpty?: boolean } = {},
): Promise<Record<string, unknown>> {
  const charset = /;\s*charset=([^;]+)/i.exec(c.req.header('content-type') ?? '')?.[1]?.trim().replace(/^"|"$/g, '').toLowerCase();
  if (charset && charset !== 'utf-8' && charset !== 'utf8') throw malformedData();
  let bytes: Uint8Array;
  try {
    bytes = new Uint8Array(await c.req.raw.clone().arrayBuffer());
  } catch {
    throw malformedData();
  }
  if (bytes.length === 0) {
    if (opts.allowEmpty) return {};
    throw malformedData();
  }
  const text = decodeUtf8Strict(bytes);
  if (text === null) {
    // Name the field when the lossy decode still parses; the rejection stands either way.
    let field: string | undefined;
    try {
      field = firstReplacementField(JSON.parse(utf8Lossy.decode(bytes)));
    } catch {
      field = undefined;
    }
    throw invalidText(field);
  }
  if (!text.trim()) {
    if (opts.allowEmpty) return {};
    throw malformedData();
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch {
    throw malformedData();
  }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) throw malformedData();
  return parsed as Record<string, unknown>;
}

/**
 * Runs before every zValidator('json', ...): the validator's own body read is lossy
 * UTF-8 and its top-level shape errors are English, so the strict read happens first
 * and the schema validation after it only ever sees a well-formed JSON object.
 */
export const strictJsonBody = createMiddleware(async (c, next) => {
  await readStrictJsonObject(c);
  await next();
});

/** Percent-decoded bytes of a URL path/query part must be valid UTF-8, not lossy U+FFFD. */
export function percentEncodingIsUtf8(part: string): boolean {
  const bytes: number[] = [];
  for (let i = 0; i < part.length; i++) {
    const hex = part[i] === '%' ? part.slice(i + 1, i + 3) : '';
    if (/^[0-9a-fA-F]{2}$/.test(hex)) {
      bytes.push(parseInt(hex, 16));
      i += 2;
    } else {
      for (const b of new TextEncoder().encode(part[i])) bytes.push(b);
    }
  }
  return decodeUtf8Strict(new Uint8Array(bytes)) !== null;
}

/**
 * Runs before query/param validators: an invalid UTF-8 percent sequence (%FF) would
 * otherwise reach the schema as U+FFFD. The field is named when a query value carries it.
 */
export const strictUrlEncoding = createMiddleware(async (c, next) => {
  const url = new URL(c.req.url);
  if (!percentEncodingIsUtf8(url.pathname) || !percentEncodingIsUtf8(url.search)) {
    let field: string | undefined;
    for (const [key, value] of url.searchParams) {
      if (key.includes('\uFFFD') || value.includes('\uFFFD')) {
        field = key;
        break;
      }
    }
    throw invalidText(field);
  }
  await next();
});
