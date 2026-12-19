/** "Rp 350.000" for 35_000_000n cents; ",50" only when there are cents. Used in messages the user reads. */
export function rupiah(cents: bigint): string {
  const negative = cents < 0n;
  const abs = negative ? -cents : cents;
  const whole = (abs / 100n).toString().replace(/\B(?=(\d{3})+(?!\d))/g, '.');
  const fraction = abs % 100n;
  return `${negative ? '-' : ''}Rp ${whole}${fraction === 0n ? '' : `,${fraction.toString().padStart(2, '0')}`}`;
}
