import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { MonthlyRevenueChart } from "@/components/charts/monthly-revenue-chart";
import { RegionChart } from "@/components/charts/region-chart";
import { getMonthlyRevenue, getRevenueByCountry } from "@/lib/queries";
import { fmtInt, fmtMoney, fmtMonth, fmtPct } from "@/lib/format";
import { cn } from "@/lib/utils";

export const revalidate = 300;

export default async function RevenuePage() {
  const [monthly, countries] = await Promise.all([
    getMonthlyRevenue(),
    getRevenueByCountry(),
  ]);

  const regions = Object.values(
    countries.reduce<Record<string, { region: string; revenue: number; transactions: number }>>(
      (acc, c) => {
        acc[c.region] ??= { region: c.region, revenue: 0, transactions: 0 };
        acc[c.region].revenue += c.revenue;
        acc[c.region].transactions += c.transactions;
        return acc;
      },
      {},
    ),
  ).sort((a, b) => b.revenue - a.revenue);

  const totalRevenue = regions.reduce((s, r) => s + r.revenue, 0);

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold">Reporting CA</h1>
        <p className="text-sm text-muted-foreground">
          Trajectoire mensuelle et répartition géographique
        </p>
      </div>

      <Card>
        <CardHeader>
          <CardTitle>CA mensuel</CardTitle>
          <CardDescription>CA brut par mois, croissance MoM au survol</CardDescription>
        </CardHeader>
        <CardContent>
          <MonthlyRevenueChart data={monthly} />
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Détail mensuel</CardTitle>
        </CardHeader>
        <CardContent>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>Mois</TableHead>
                <TableHead className="text-right">Transactions</TableHead>
                <TableHead className="text-right">CA brut</TableHead>
                <TableHead className="text-right">Annulations</TableHead>
                <TableHead className="text-right">Taux d&apos;annulation</TableHead>
                <TableHead className="text-right">Croissance MoM</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {monthly.map((m) => (
                <TableRow key={m.month}>
                  <TableCell className="font-medium capitalize">{fmtMonth(m.month)}</TableCell>
                  <TableCell className="text-right tabular-nums">{fmtInt(m.transactions)}</TableCell>
                  <TableCell className="text-right tabular-nums">{fmtMoney(m.gross)}</TableCell>
                  <TableCell className="text-right tabular-nums">{fmtMoney(m.cancelled)}</TableCell>
                  <TableCell className="text-right tabular-nums">
                    {m.cancel_rate !== null ? `${m.cancel_rate.toLocaleString("fr-FR")} %` : "—"}
                  </TableCell>
                  <TableCell
                    className={cn(
                      "text-right tabular-nums",
                      m.mom_pct !== null && m.mom_pct < 0 && "text-red-600 dark:text-red-400",
                      m.mom_pct !== null && m.mom_pct > 0 && "text-emerald-600 dark:text-emerald-400",
                    )}
                  >
                    {fmtPct(m.mom_pct)}
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </CardContent>
      </Card>

      <div className="grid gap-6 lg:grid-cols-2">
        <Card>
          <CardHeader>
            <CardTitle>CA par région</CardTitle>
            <CardDescription>Hors transactions annulées</CardDescription>
          </CardHeader>
          <CardContent>
            <RegionChart data={regions} />
          </CardContent>
        </Card>

        <Card>
          <CardHeader>
            <CardTitle>Drill-down région → pays</CardTitle>
            <CardDescription>Top 15 pays par CA</CardDescription>
          </CardHeader>
          <CardContent>
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>Pays</TableHead>
                  <TableHead>Région</TableHead>
                  <TableHead className="text-right">CA brut</TableHead>
                  <TableHead className="text-right">Part</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {countries.slice(0, 15).map((c) => (
                  <TableRow key={c.country}>
                    <TableCell className="font-medium">{c.country}</TableCell>
                    <TableCell className="text-muted-foreground">{c.region}</TableCell>
                    <TableCell className="text-right tabular-nums">{fmtMoney(c.revenue)}</TableCell>
                    <TableCell className="text-right tabular-nums">
                      {((100 * c.revenue) / totalRevenue).toLocaleString("fr-FR", {
                        maximumFractionDigits: 2,
                      })}{" "}
                      %
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </CardContent>
        </Card>
      </div>
    </div>
  );
}
