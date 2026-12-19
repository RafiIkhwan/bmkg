import { createCipheriv, randomBytes } from 'node:crypto';
import { describe, expect, it } from 'vitest';
import { csvCell } from '../src/lib/csv.ts';
import { decryptReceipt, encryptReceipt, parseReceiptKey } from '../src/lib/receipts.ts';

describe('Wave 3', () => {
  const key = Buffer.alloc(32, 3);
  const path = '12/123e4567-e89b-12d3-a456-426614174000.jpg';
  const plain = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]);
  it('BMKG2 AES-GCM round trip is bound to its path; tamper and corrupt files are a domain error', () => {
    const enc = encryptReceipt(plain, key, path);
    expect(enc.subarray(0, 5).toString()).toBe('BMKG2');
    expect(decryptReceipt(enc, key, path)).toEqual(plain);
    // Same ciphertext copied onto another receipt's path must not decrypt (AAD).
    expect(() => decryptReceipt(enc, key, '99/123e4567-e89b-12d3-a456-426614174000.jpg')).toThrowError(expect.objectContaining({ code: 'RECEIPT_CORRUPT', status: 422 }));
    const tampered = Buffer.from(enc);
    tampered[tampered.length - 1] ^= 1;
    expect(() => decryptReceipt(tampered, key, path)).toThrowError(expect.objectContaining({ code: 'RECEIPT_CORRUPT' }));
    // Damaged magic: ciphertext is never handed back as a legacy image.
    const damaged = Buffer.from(enc);
    damaged[0] = 0x58;
    expect(() => decryptReceipt(damaged, key, path)).toThrowError(expect.objectContaining({ code: 'RECEIPT_CORRUPT' }));
    expect(() => decryptReceipt(new Uint8Array([1, 2, 3, 4]), key, path)).toThrowError(expect.objectContaining({ code: 'RECEIPT_CORRUPT' }));
    expect(() => decryptReceipt(enc.subarray(0, 20), key, path)).toThrowError(expect.objectContaining({ code: 'RECEIPT_CORRUPT' }));
  });
  it('BMKG1 and real legacy images stay readable', () => {
    const iv = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', key, iv);
    const body = Buffer.concat([cipher.update(plain), cipher.final()]);
    const v1 = Buffer.concat([Buffer.from('BMKG1'), iv, cipher.getAuthTag(), body]);
    expect(decryptReceipt(v1, key, path)).toEqual(plain);
    expect(decryptReceipt(plain, key, path)).toEqual(plain);
    const webp = new Uint8Array(Buffer.concat([Buffer.from('RIFF'), Buffer.alloc(4), Buffer.from('WEBP'), Buffer.from([1])]));
    expect(decryptReceipt(webp, key, path)).toEqual(webp);
  });
  it('key is mandatory and exactly 32 bytes', () => {
    expect(() => parseReceiptKey(undefined)).toThrow();
    expect(() => parseReceiptKey(Buffer.alloc(16).toString('base64'))).toThrow();
    expect(parseReceiptKey(key.toString('base64'))).toEqual(key);
  });
  it('CSV formula (also behind whitespace/BOM) and quoting', () => {
    expect(csvCell('=2+2')).toBe("'=2+2");
    expect(csvCell('@x')).toBe("'@x");
    expect(csvCell('  =2+2')).toBe("'  =2+2");
    expect(csvCell('\uFEFF=2+2')).toBe("'\uFEFF=2+2");
    expect(csvCell('\t=2+2')).toBe("'\t=2+2");
    expect(csvCell(' -2+2')).toBe("' -2+2");
    expect(csvCell('kopi = enak')).toBe('kopi = enak');
    expect(csvCell('a,"b"')).toBe('"a,""b"""');
  });
});
