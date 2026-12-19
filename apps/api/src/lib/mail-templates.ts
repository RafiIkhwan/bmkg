import type { MailMessage } from './mailer.ts';

const escapeHtml = (s: string) =>
  s.replace(/[&<>"']/g, (ch) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[ch]!);

/** One layout for both mails: a heading, a short paragraph, one big button and the plain link as fallback. */
function layout(o: { heading: string; paragraph: string; button: string; link: string; footer: string }): { html: string; text: string } {
  const link = escapeHtml(o.link);
  const html = `<!doctype html><html lang="id"><body style="margin:0;background:#F6F7FA;font-family:Arial,Helvetica,sans-serif;color:#141624">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center" style="padding:32px 16px">
<table role="presentation" width="100%" style="max-width:480px;background:#FFFFFF;border-radius:16px;padding:32px" cellpadding="0" cellspacing="0"><tr><td>
<p style="margin:0 0 4px;font-size:13px;font-weight:700;letter-spacing:.04em;color:#4643C7">BMKG</p>
<h1 style="margin:0 0 12px;font-size:22px;line-height:28px">${escapeHtml(o.heading)}</h1>
<p style="margin:0 0 24px;font-size:15px;line-height:22px;color:#52586B">${escapeHtml(o.paragraph)}</p>
<p style="margin:0 0 24px"><a href="${link}" style="display:inline-block;background:#161826;color:#FFFFFF;text-decoration:none;font-weight:700;font-size:15px;padding:14px 24px;border-radius:12px">${escapeHtml(o.button)}</a></p>
<p style="margin:0 0 8px;font-size:12px;line-height:18px;color:#636A80">Tombol tidak berfungsi? Salin link ini ke browser:<br><span style="word-break:break-all">${link}</span></p>
<p style="margin:16px 0 0;font-size:12px;line-height:18px;color:#636A80">${escapeHtml(o.footer)}</p>
</td></tr></table></td></tr></table></body></html>`;
  const text = `${o.heading}\n\n${o.paragraph}\n\n${o.button}: ${o.link}\n\n${o.footer}`;
  return { html, text };
}

export function inviteEmail(to: string, o: { link: string; invitedByName: string | null; expiresInDays: number }): MailMessage {
  const who = o.invitedByName ? `${o.invitedByName} mengundangmu` : 'Kamu diundang';
  const body = layout({
    heading: 'Selamat datang di BMKG',
    paragraph: `${who} untuk mulai mengatur keuangan bersama BMKG. Ketuk tombol di bawah untuk menyelesaikan akunmu. Link berlaku ${o.expiresInDays} hari.`,
    button: 'Aktifkan Akun',
    link: o.link,
    footer: 'Tidak merasa diundang? Abaikan email ini, tidak ada yang berubah di akunmu.',
  });
  return { to, subject: 'Undangan BMKG: aktifkan akunmu', ...body };
}

export function resetPasswordEmail(to: string, o: { link: string; expiresInMinutes: number }): MailMessage {
  const body = layout({
    heading: 'Buat kata sandi baru',
    paragraph: `Kami menerima permintaan untuk mengatur ulang kata sandi BMKG-mu. Link berlaku ${o.expiresInMinutes} menit dan hanya bisa dipakai sekali. Setelah diganti, perangkat lain akan dikeluarkan.`,
    button: 'Buat Kata Sandi Baru',
    link: o.link,
    footer: 'Bukan kamu yang meminta? Abaikan email ini, kata sandimu tetap aman.',
  });
  return { to, subject: 'Atur ulang kata sandi BMKG', ...body };
}
