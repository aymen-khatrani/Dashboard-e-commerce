import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { KpiCard } from "@/components/kpi-card";
import { DailyRevenueChart } from "@/components/charts/daily-revenue-chart";
import { getDailyRevenue, getKpis, getTopProducts } from "@/lib/queries";
import { fmtInt, fmtMoney, fmtMoneyCompact } from "@/lib/format";
import Link from "next/link";

export const revalidate = 300;

export default async function Home() {
  const [kpis, daily, topProducts] = await Promise.all([
    getKpis(),
    getDailyRevenue(),
    getTopProducts(undefined, "revenue"),
  ]);

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold">Vue exécutive</h1>
        <p className="text-sm text-muted-foreground">
          Données servies par les vues matérialisées du schéma{" "}
          <code className="font-mono text-xs">analytics_ecommerce</code>
        </p>
      </div>

      <div className="grid grid-cols-2 gap-4 lg:grid-cols-5">
        <KpiCard label="CA brut total" value={fmtMoneyCompact(kpis.gross_revenue)} />
        <KpiCard label="Transactions" value={fmtInt(kpis.transactions)} />
        <KpiCard
          label="Panier moyen"
          value={fmtMoney(kpis.gross_revenue / kpis.transactions)}
        />
        <KpiCard
          label="Clients"
          value={fmtInt(kpis.customers)}
          hint={`${fmtInt(kpis.products)} produits`}
        />
        <KpiCard
          label="Anomalies ouvertes"
          value={fmtInt(kpis.open_issues)}
          accent={kpis.open_issues > 0 ? "danger" : "ok"}
          hint="Voir Qualité & anomalies"
        />
      </div>

      <Card>
        <CardHeader>
          <CardTitle>CA journalier</CardTitle>
          <CardDescription>
            CA brut quotidien et moyenne mobile 7 jours (mv_revenue_daily)
          </CardDescription>
        </CardHeader>
        <CardContent>
          <DailyRevenueChart data={daily} />
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Top 5 produits</CardTitle>
          <CardDescription>
            Sur toute la période —{" "}
            <Link href="/products" className="underline underline-offset-2">
              voir le classement complet
            </Link>
          </CardDescription>
        </CardHeader>
        <CardContent>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>Produit</TableHead>
                <TableHead>Catégorie</TableHead>
                <TableHead className="text-right">Unités</TableHead>
                <TableHead className="text-right">CA brut</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {topProducts.slice(0, 5).map((p) => (
                <TableRow key={p.product_no}>
                  <TableCell className="font-medium">{p.product_name}</TableCell>
                  <TableCell className="text-muted-foreground">{p.category}</TableCell>
                  <TableCell className="text-right tabular-nums">{fmtInt(p.units)}</TableCell>
                  <TableCell className="text-right tabular-nums">{fmtMoney(p.revenue)}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </CardContent>
      </Card>
    </div>
  );
}
