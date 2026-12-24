// Ways to tip the project. An empty value hides that card; with every value empty the whole
// Sponsor section and its nav link are left out of the page.
//
// QR images live in website/public/sponsor/ so the READMEs can link the same files.

export type CryptoAddress = {
  /** Chip label, e.g. "USDT (TRC-20)". */
  label: string;
  /** Network shown under the address; sending on another network loses the funds. */
  network: string;
  address: string;
};

export type SponsorLink = {
  label: string;
  href: string;
};

export const sponsor = {
  /** Path under public/, e.g. "/sponsor/wechat.png". */
  wechatQr: "",
  alipayQr: "",
  crypto: [] as CryptoAddress[],
  /** Card / PayPal pages (Buy Me a Coffee, Ko-fi, Afdian). The first is the primary button. */
  links: [] as SponsorLink[],
};

export const hasSponsor =
  Boolean(sponsor.wechatQr || sponsor.alipayQr) || sponsor.crypto.length > 0 || sponsor.links.length > 0;
