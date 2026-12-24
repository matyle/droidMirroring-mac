import { withBase } from "../i18n";

// Ways to tip the project. An empty value hides that card; with every value empty the whole
// Sponsor section and its nav link are left out of the page.
//
// QR images live in website/public/sponsor/ so the READMEs can link the same files.

export type CryptoAddress = {
  /** Chip label, e.g. "USDT (TRC-20)". */
  label: string;
  /** Networks this address accepts; sending on any other network loses the funds. */
  networks: string[];
  address: string;
};

export type SponsorLink = {
  label: string;
  href: string;
};

export const sponsor = {
  /** URL of an image under public/sponsor/. */
  wechatQr: withBase("/sponsor/wechat.png"),
  alipayQr: withBase("/sponsor/alipay.png"),
  // A Binance deposit address: one EVM address, credited on each network listed.
  crypto: [
    {
      label: "USDT",
      networks: ["BNB Smart Chain (BEP20)", "Ethereum (ERC20)", "Arbitrum One", "Plasma"],
      address: "0xe2e663e673c689f60fae7920688e902c5e0ef66d",
    },
  ] as CryptoAddress[],
  /** Card / PayPal pages (Buy Me a Coffee, Ko-fi, Afdian). The first is the primary button. */
  links: [] as SponsorLink[],
};

export const hasSponsor =
  Boolean(sponsor.wechatQr || sponsor.alipayQr) || sponsor.crypto.length > 0 || sponsor.links.length > 0;
