// Pengirim email untuk undangan dan reset kata sandi (REVAMP-PLAN §4.2).
// `resend` = driver utama (REST, tanpa SDK agar ringan di VM 4 GiB), `smtp` = nodemailer, `console` = dev/test.

export type MailMessage = { to: string; subject: string; text: string; html: string };

export interface Mailer {
  send(message: MailMessage): Promise<void>;
}

/** Dev: prints the mail (including its link) instead of sending it. Never use in production. */
export function createConsoleMailer(log: (line: string) => void = console.log): Mailer {
  return {
    async send(m) {
      log(`[mail:console] to=${m.to} subject="${m.subject}"\n${m.text}`);
    },
  };
}

/** Tests: keeps every message in `outbox`; set `failNext` to simulate a provider outage. */
export function createMemoryMailer(): Mailer & { outbox: MailMessage[]; failNext: boolean } {
  const mailer = {
    outbox: [] as MailMessage[],
    failNext: false,
    async send(m: MailMessage) {
      if (mailer.failNext) {
        mailer.failNext = false;
        throw new Error('mail provider down');
      }
      mailer.outbox.push(m);
    },
  };
  return mailer;
}

type FetchLike = (url: string, init: { method: string; headers: Record<string, string>; body: string }) => Promise<{ ok: boolean; status: number; text(): Promise<string> }>;

/** https://resend.com/docs/api-reference/emails/send-email. Direct HTTP calls need a User-Agent. */
export function createResendMailer(opts: { apiKey: string; from: string; fetchImpl?: FetchLike }): Mailer {
  const doFetch: FetchLike = opts.fetchImpl ?? ((url, init) => fetch(url, init));
  return {
    async send(m) {
      const res = await doFetch('https://api.resend.com/emails', {
        method: 'POST',
        headers: { Authorization: `Bearer ${opts.apiKey}`, 'Content-Type': 'application/json', 'User-Agent': 'bmkg-api/1.0' },
        body: JSON.stringify({ from: opts.from, to: [m.to], subject: m.subject, html: m.html, text: m.text }),
      });
      if (!res.ok) throw new Error(`resend responded ${res.status}: ${(await res.text()).slice(0, 200)}`);
    },
  };
}

/** `url` is a nodemailer connection URL, e.g. smtps://user:pass@smtp.example.com:465. */
export function createSmtpMailer(opts: { url: string; from: string }): Mailer {
  let transporter: Promise<{ sendMail(m: Record<string, unknown>): Promise<unknown> }> | undefined;
  return {
    async send(m) {
      transporter ??= import('nodemailer').then((mod) => mod.default.createTransport(opts.url));
      await (await transporter).sendMail({ from: opts.from, to: m.to, subject: m.subject, text: m.text, html: m.html });
    },
  };
}

export type MailEnv = { MAIL_PROVIDER: 'console' | 'resend' | 'smtp'; MAIL_FROM: string; RESEND_API_KEY?: string; SMTP_URL?: string };

export function createMailer(env: MailEnv): Mailer {
  if (env.MAIL_PROVIDER === 'resend') {
    if (!env.RESEND_API_KEY) throw new Error('MAIL_PROVIDER=resend needs RESEND_API_KEY');
    return createResendMailer({ apiKey: env.RESEND_API_KEY, from: env.MAIL_FROM });
  }
  if (env.MAIL_PROVIDER === 'smtp') {
    if (!env.SMTP_URL) throw new Error('MAIL_PROVIDER=smtp needs SMTP_URL');
    return createSmtpMailer({ url: env.SMTP_URL, from: env.MAIL_FROM });
  }
  return createConsoleMailer();
}
