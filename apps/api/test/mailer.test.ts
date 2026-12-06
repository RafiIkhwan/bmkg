import { describe, expect, it } from 'vitest';
import { inviteEmail, resetPasswordEmail } from '../src/lib/mail-templates.ts';
import { createConsoleMailer, createMailer, createMemoryMailer, createResendMailer } from '../src/lib/mailer.ts';

const message = { to: 'dina@test.bmkg', subject: 'Halo', text: 'teks', html: '<p>html</p>' };

describe('mailers', () => {
  it('resend: POSTs the documented JSON with a Bearer key and a User-Agent', async () => {
    const calls: { url: string; init: { method: string; headers: Record<string, string>; body: string } }[] = [];
    const mailer = createResendMailer({
      apiKey: 're_test_key',
      from: 'BMKG <no-reply@bmkg.test>',
      fetchImpl: async (url, init) => {
        calls.push({ url, init });
        return { ok: true, status: 200, text: async () => '{"id":"abc"}' };
      },
    });
    await mailer.send(message);
    expect(calls).toHaveLength(1);
    expect(calls[0].url).toBe('https://api.resend.com/emails');
    expect(calls[0].init.method).toBe('POST');
    expect(calls[0].init.headers).toMatchObject({ Authorization: 'Bearer re_test_key', 'Content-Type': 'application/json' });
    expect(calls[0].init.headers['User-Agent']).toBeTruthy();
    expect(JSON.parse(calls[0].init.body)).toEqual({ from: 'BMKG <no-reply@bmkg.test>', to: ['dina@test.bmkg'], subject: 'Halo', html: '<p>html</p>', text: 'teks' });
  });

  it('resend: a non-2xx answer throws without leaking the key', async () => {
    const mailer = createResendMailer({
      apiKey: 're_secret_value',
      from: 'a@b.c',
      fetchImpl: async () => ({ ok: false, status: 403, text: async () => '{"message":"domain not verified"}' }),
    });
    const err = await mailer.send(message).catch((e: Error) => e);
    expect(err).toBeInstanceOf(Error);
    expect((err as Error).message).toContain('403');
    expect((err as Error).message).not.toContain('re_secret_value');
  });

  it('createMailer insists on the credentials of the chosen provider', () => {
    expect(() => createMailer({ MAIL_PROVIDER: 'resend', MAIL_FROM: 'a@b.c' })).toThrow(/RESEND_API_KEY/);
    expect(() => createMailer({ MAIL_PROVIDER: 'smtp', MAIL_FROM: 'a@b.c' })).toThrow(/SMTP_URL/);
    expect(createMailer({ MAIL_PROVIDER: 'console', MAIL_FROM: 'a@b.c' })).toBeDefined();
    expect(createMailer({ MAIL_PROVIDER: 'resend', MAIL_FROM: 'a@b.c', RESEND_API_KEY: 're_x' })).toBeDefined();
  });

  it('console and memory mailers behave as documented', async () => {
    const lines: string[] = [];
    await createConsoleMailer((l) => lines.push(l)).send(message);
    expect(lines[0]).toContain('to=dina@test.bmkg');

    const memory = createMemoryMailer();
    await memory.send(message);
    memory.failNext = true;
    await expect(memory.send(message)).rejects.toThrow('mail provider down');
    await memory.send(message);
    expect(memory.outbox).toHaveLength(2);
  });
});

describe('mail templates', () => {
  it('invite mail: Indonesian, one button, the link twice (button and fallback), escaped', () => {
    const mail = inviteEmail('dina@test.bmkg', { link: 'https://bmkg.test/invite/abc', invitedByName: 'Rina <admin>', expiresInDays: 7 });
    expect(mail.to).toBe('dina@test.bmkg');
    expect(mail.subject).toBe('Undangan BMKG: aktifkan akunmu');
    expect(mail.text).toContain('Rina <admin> mengundangmu');
    expect(mail.html).toContain('Rina &lt;admin&gt; mengundangmu');
    expect(mail.html).not.toContain('Rina <admin>');
    expect(mail.html.match(/https:\/\/bmkg\.test\/invite\/abc/g)).toHaveLength(2);
    expect(mail.text).toContain('Aktifkan Akun: https://bmkg.test/invite/abc');
  });

  it('reset mail: says 30 minutes, single use and that other devices are signed out', () => {
    const mail = resetPasswordEmail('dina@test.bmkg', { link: 'https://bmkg.test/reset-password/abc', expiresInMinutes: 30 });
    expect(mail.subject).toBe('Atur ulang kata sandi BMKG');
    expect(mail.text).toContain('30 menit');
    expect(mail.text).toContain('sekali');
    expect(mail.text).toContain('perangkat lain');
  });
});
