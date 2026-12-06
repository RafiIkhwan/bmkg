import { describe, expect, it } from 'vitest';
import { errorBody } from '../src/lib/http.ts';
import { api, registerUser } from './helpers.ts';

describe('error contract (REVAMP-PLAN §8): a superset of { code, message }', () => {
  it('errorBody always carries a title and only adds the optional parts that apply', () => {
    expect(errorBody('NOT_FOUND', 'Tidak ada.')).toEqual({ error: { code: 'NOT_FOUND', title: 'Tidak ditemukan', message: 'Tidak ada.' } });
    expect(errorBody('KODE_BARU', 'Pesan.').error.title).toBe('Ada yang perlu diperbaiki');
    expect(
      errorBody('EXCEEDS_FREE_BALANCE', 'Maksimal Rp 350.000.', {
        field: 'amount',
        actionHint: 'Sesuaikan nominal',
        details: [{ field: 'amount', message: 'Maksimal Rp 350.000 dari saldo Aman Dipakai.' }],
      }).error,
    ).toEqual({
      code: 'EXCEEDS_FREE_BALANCE',
      title: 'Saldo Aman Dipakai tidak cukup',
      message: 'Maksimal Rp 350.000.',
      field: 'amount',
      actionHint: 'Sesuaikan nominal',
      details: [{ field: 'amount', message: 'Maksimal Rp 350.000 dari saldo Aman Dipakai.' }],
    });
  });

  it('validation errors name the first bad field and list every problem', async () => {
    const u = await registerUser();
    const res = await api('POST', '/transactions', { token: u.accessToken, body: { type: 'bukan-tipe', amount: '0', accountId: 'x' } });
    expect(res.status).toBe(400);
    const { error } = await res.json();
    expect(error.code).toBe('VALIDATION');
    expect(error.title).toBe('Data belum benar');
    expect(typeof error.field).toBe('string');
    expect(error.field.length).toBeGreaterThan(0);
    expect(error.details.length).toBeGreaterThanOrEqual(2);
    expect(error.details.map((d: { field: string }) => d.field)).toEqual(expect.arrayContaining(['type', 'amount', 'accountId']));
    expect(error.message).toBe(error.details[0].message);
  });

  it('401, 404 and unknown routes all carry titles', async () => {
    const noAuth = (await (await api('GET', '/transactions')).json()).error;
    expect(noAuth).toMatchObject({ code: 'UNAUTHORIZED', title: 'Perlu masuk dulu' });

    const u = await registerUser();
    const missing = (await (await api('GET', '/transactions/999999999', { token: u.accessToken })).json()).error;
    expect(missing).toMatchObject({ code: 'NOT_FOUND', title: 'Tidak ditemukan' });

    const route = await api('GET', '/tidak-ada');
    expect(route.status).toBe(404);
    expect((await route.json()).error).toMatchObject({ code: 'NOT_FOUND', title: 'Tidak ditemukan' });
  });

  it('wrong credentials suggest the next step instead of just saying no', async () => {
    const u = await registerUser();
    const res = await api('POST', '/auth/login', { body: { email: u.email, password: 'salah-sekali' } });
    expect(res.status).toBe(401);
    expect((await res.json()).error).toMatchObject({
      code: 'INVALID_CREDENTIALS',
      title: 'Email atau kata sandi salah',
      actionHint: 'Lupa kata sandi?',
    });
  });

  it('money errors say how much is left and what to do (kantong, Aman Dipakai, dompet)', async () => {
    const u = await registerUser();
    const call = async (method: string, path: string, body?: unknown) => {
      const res = await api(method, path, { token: u.accessToken, body });
      return { status: res.status, body: res.status === 204 ? null : await res.json() };
    };
    const { body: acc } = await call('POST', '/accounts', { name: 'BCA', type: 'bank', initialBalance: 350000 });
    const { body: pk } = await call('POST', '/pockets', { name: 'Liburan', kind: 'pocket' });
    const pocketId = pk.pocket.id as number;

    const tooMuch = await call('POST', `/pockets/${pocketId}/allocations`, { direction: 'allocate', amount: 500000 });
    expect(tooMuch.status).toBe(400);
    expect(tooMuch.body.error).toEqual({
      code: 'EXCEEDS_FREE_BALANCE',
      title: 'Saldo Aman Dipakai tidak cukup',
      message: 'Sisa Aman Dipakai hanya Rp 350.000. Kurangi nominal atau tarik dana dari kantong lain dulu.',
      field: 'amount',
      actionHint: 'Maks',
      details: [{ field: 'amount', message: 'Maksimal Rp 350.000 dari saldo Aman Dipakai.' }],
    });

    expect((await call('POST', `/pockets/${pocketId}/allocations`, { direction: 'allocate', amount: 120000 })).status).toBeLessThan(300);
    const overdraw = await call('POST', `/pockets/${pocketId}/allocations`, { direction: 'withdraw', amount: 200000 });
    expect(overdraw.body.error).toMatchObject({
      code: 'EXCEEDS_POCKET',
      title: 'Melebihi isi kantong',
      message: 'Isi kantong ini hanya Rp 120.000. Masukkan nominal maksimal Rp 120.000 untuk ditarik.',
      actionHint: 'Tarik Semua',
    });

    const archive = await call('PATCH', `/pockets/${pocketId}`, { status: 'archived' });
    expect(archive.status).toBe(409);
    expect(archive.body.error).toMatchObject({ code: 'POCKET_NOT_EMPTY', message: 'Tarik seluruh dana (Rp 120.000) dulu sebelum mengarsipkan kantong ini.' });

    const { body: other } = await call('POST', '/accounts', { name: 'Jago', type: 'bank', initialBalance: 5000 });
    const same = await call('POST', '/transactions', { type: 'transfer', amount: 1000, accountId: acc.account.id, destinationAccountId: acc.account.id });
    expect(same.body.error).toMatchObject({ code: 'SAME_ACCOUNT', title: 'Dompet asal & tujuan sama', field: 'destinationAccountId' });

    await call('POST', '/transactions', { type: 'expense', amount: 1000, accountId: other.account.id });
    const inUse = await call('DELETE', `/accounts/${other.account.id}`);
    expect(inUse.status).toBe(409);
    expect(inUse.body.error).toMatchObject({ code: 'IN_USE', title: 'Dompet tidak bisa dihapus', actionHint: 'Arsipkan' });
  });

  it('uses "kata sandi" everywhere, never "password", in what the user reads', async () => {
    const u = await registerUser();
    const short = await api('POST', '/auth/change-password', { token: u.accessToken, body: { oldPassword: u.password, newPassword: 'pendek' } });
    expect((await short.json()).error.message).toBe('Kata sandi minimal 8 karakter.');
    const wrong = await api('POST', '/auth/change-password', { token: u.accessToken, body: { oldPassword: 'bukan-ini', newPassword: 'barubaru123' } });
    const { error } = await wrong.json();
    expect(error).toMatchObject({ code: 'WRONG_PASSWORD', field: 'oldPassword', title: 'Kata sandi lama salah' });
    expect(error.message).not.toMatch(/password/i);
  });
});
