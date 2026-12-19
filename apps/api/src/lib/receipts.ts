import { createCipheriv, createDecipheriv, randomBytes, randomUUID } from 'node:crypto';
import { mkdir, readFile, statfs, unlink, writeFile } from 'node:fs/promises';
import { join, resolve, sep } from 'node:path';
import { ApiError } from './http.ts';

// FR-007 receipt photos on the mounted volume (RECEIPTS_DIR). Paths are generated here and only
// ever served through authorised endpoints; the folder is never exposed as static files.

export const MAX_RECEIPT_BYTES = 500 * 1024;

export type ReceiptFormat = 'jpg' | 'webp';

export class StorageFullError extends Error {
  constructor() {
    super('receipt storage is full');
  }
}

export type ReceiptStore = {
  /** Writes the photo and returns its relative path ("12/<uuid>.jpg"). Throws StorageFullError. */
  save(userId: number, bytes: Uint8Array, format: ReceiptFormat): Promise<string>;
  /** Null when the file is gone. */
  read(path: string): Promise<{ bytes: Uint8Array; contentType: string } | null>;
  /** Deletes the file; a missing file is fine. */
  remove(path: string): Promise<void>;
};

/** JPEG or WebP by magic bytes; the client's declared type is not trusted. */
export function sniffFormat(b: Uint8Array): ReceiptFormat | null {
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return 'jpg';
  const ascii = (from: number, to: number) => String.fromCharCode(...b.subarray(from, to));
  if (b.length >= 12 && ascii(0, 4) === 'RIFF' && ascii(8, 12) === 'WEBP') return 'webp';
  return null;
}

const NO_RECEIPT = new ApiError(404, 'NO_RECEIPT', 'Foto struk tidak tersedia.');

/**
 * Body and headers for an authorised download. Callers must already have checked that the row
 * holding [path] belongs to the requesting user. 404 when there is no photo (any more).
 */
export async function receiptResponse(store: ReceiptStore, path: string | null) {
  if (!path) throw NO_RECEIPT;
  const file = await store.read(path);
  if (!file) throw NO_RECEIPT;
  return {
    bytes: new Uint8Array(file.bytes),
    headers: { 'Content-Type': file.contentType, 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff' },
  };
}

const MAGIC_V1 = Buffer.from('BMKG1');
const MAGIC_V2 = Buffer.from('BMKG2');
const CORRUPT = () => new ApiError(422, 'RECEIPT_CORRUPT', 'Foto struk rusak atau tidak bisa dibaca. Catatan transaksinya tetap aman; unggah ulang fotonya bila masih ada.');
export function parseReceiptKey(value: string | undefined): Buffer {
  if (!value) throw new Error('RECEIPT_ENCRYPTION_KEY is required');
  const key = Buffer.from(value, 'base64');
  if (key.length !== 32 || key.toString('base64') !== value) throw new Error('RECEIPT_ENCRYPTION_KEY must be base64 for exactly 32 bytes');
  return key;
}
/**
 * New files are BMKG2: AES-256-GCM with the canonical relative path as AAD, so a ciphertext
 * copied onto another receipt's path no longer decrypts. BMKG1 (no AAD) stays readable.
 */
export function encryptReceipt(bytes: Uint8Array, key: Buffer, path: string): Buffer {
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', key, iv);
  cipher.setAAD(Buffer.from(path, 'utf8'));
  const body = Buffer.concat([cipher.update(bytes), cipher.final()]);
  return Buffer.concat([MAGIC_V2, iv, cipher.getAuthTag(), body]);
}
export function decryptReceipt(bytes: Uint8Array, key: Buffer, path?: string): Uint8Array {
  const b = Buffer.from(bytes);
  const v2 = b.subarray(0, MAGIC_V2.length).equals(MAGIC_V2);
  if (!v2 && !b.subarray(0, MAGIC_V1.length).equals(MAGIC_V1)) {
    // Legacy plaintext only when it really is a JPEG/WebP; damaged magic must never hand
    // ciphertext back as an image.
    if (!sniffFormat(b)) throw CORRUPT();
    return new Uint8Array(b);
  }
  if (b.length < 33 || (v2 && !path)) throw CORRUPT();
  try {
    const decipher = createDecipheriv('aes-256-gcm', key, b.subarray(5, 17));
    if (v2) decipher.setAAD(Buffer.from(path!, 'utf8'));
    decipher.setAuthTag(b.subarray(17, 33));
    const plain = new Uint8Array(Buffer.concat([decipher.update(b.subarray(33)), decipher.final()]));
    if (!sniffFormat(plain)) throw CORRUPT();
    return plain;
  } catch (err) {
    if (err instanceof ApiError) throw err;
    throw CORRUPT();
  }
}
const PATH_SHAPE = /^\d+\/[0-9a-f-]{36}\.(jpg|webp)$/;
const CONTENT_TYPE = { jpg: 'image/jpeg', webp: 'image/webp' } as const;
const isDiskFull = (err: unknown) => ['ENOSPC', 'EDQUOT'].includes((err as { code?: string }).code ?? '');

export function createReceiptStore(
  root: string,
  opts: { encryptionKey: Buffer; minFreeBytes?: number; freeBytes?: (dir: string) => Promise<number> },
): ReceiptStore {
  const base = resolve(root);
  const minFree = opts.minFreeBytes ?? 512 * 1024 * 1024;
  const freeBytes =
    opts.freeBytes ??
    (async (dir: string) => {
      const s = await statfs(dir);
      return Number(s.bavail) * Number(s.bsize);
    });

  const absolute = (path: string) => {
    if (!PATH_SHAPE.test(path)) throw new Error(`unexpected receipt path: ${path}`);
    const full = resolve(base, path);
    if (!full.startsWith(base + sep)) throw new Error(`receipt path escapes the store: ${path}`);
    return full;
  };

  return {
    async save(userId, bytes, format) {
      const dir = join(base, String(userId));
      await mkdir(dir, { recursive: true });
      // Keep headroom for MySQL and the OS on the 70 GiB disk instead of filling it to the last byte.
      if ((await freeBytes(dir)) - bytes.length < minFree) throw new StorageFullError();
      const path = `${userId}/${randomUUID()}.${format}`;
      try {
        await writeFile(absolute(path), encryptReceipt(bytes, opts.encryptionKey, path), { flag: 'wx' });
      } catch (err) {
        if (!isDiskFull(err)) throw err;
        await unlink(absolute(path)).catch(() => {});
        throw new StorageFullError();
      }
      return path;
    },
    async read(path) {
      try {
        const bytes = await readFile(absolute(path));
        return { bytes: decryptReceipt(bytes, opts.encryptionKey, path), contentType: CONTENT_TYPE[path.endsWith('.webp') ? 'webp' : 'jpg'] };
      } catch (err) {
        if ((err as { code?: string }).code === 'ENOENT') return null;
        throw err;
      }
    },
    async remove(path) {
      try {
        await unlink(absolute(path));
      } catch (err) {
        if ((err as { code?: string }).code !== 'ENOENT') throw err;
      }
    },
  };
}
