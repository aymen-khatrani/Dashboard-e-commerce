const nf = new Intl.NumberFormat("fr-FR", { maximumFractionDigits: 0 });
const nfCompact = new Intl.NumberFormat("fr-FR", {
  notation: "compact",
  maximumFractionDigits: 1,
});

export const fmtMoney = (v: number) => `${nf.format(v)} £`;
export const fmtMoneyCompact = (v: number) => `${nfCompact.format(v)} £`;
export const fmtInt = (v: number) => nf.format(v);
export const fmtIntCompact = (v: number) => nfCompact.format(v);

export const fmtPct = (v: number | null) =>
  v === null || v === undefined ? "—" : `${v > 0 ? "+" : ""}${v.toLocaleString("fr-FR")} %`;

export const fmtDay = (iso: string) =>
  new Intl.DateTimeFormat("fr-FR", { day: "numeric", month: "short", year: "2-digit" }).format(
    new Date(iso),
  );

export const fmtMonth = (iso: string) =>
  new Intl.DateTimeFormat("fr-FR", { month: "short", year: "2-digit" }).format(new Date(iso));

export const fmtDateTime = (iso: string) =>
  new Intl.DateTimeFormat("fr-FR", { dateStyle: "short", timeStyle: "short" }).format(
    new Date(iso),
  );
