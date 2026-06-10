import Link from "next/link";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { getTopCustomers, type CustomerSort } from "@/lib/queries";
import { fmtInt, fmtMoney } from "@/lib/format";
import { cn } from "@/lib/utils";
import { ArrowDown } from "lucide-react";

const SORTS: { key: CustomerSort; label: string }[] = [
  { key: "revenue", label: "CA brut" },
  { key: "orders", label: "Commandes" },
  { key: "avg_basket", label: "Panier moyen" },
  { key: "active_months", label: "Mois actifs" },
];

const SORT_KEYS = SORTS.map((s) => s.key);

export default async function CustomersPage({
  searchParams,
}: {
  searchParams: Promise<{ sort?: string }>;
}) {
  const params = await searchParams;
  const sort: CustomerSort = SORT_KEYS.includes(params.sort as CustomerSort)
    ? (params.sort as CustomerSort)
    : "revenue";

  const customers = await getTopCustomers(sort);

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold">Top clients</h1>
        <p className="text-sm text-muted-foreground">
          Top 50 issu de mv_revenue_by_customer — tri par colonne
        </p>
      </div>

      <Card>
        <CardHeader>
          <CardTitle>Classement clients</CardTitle>
          <CardDescription>
            CA, fréquence d&apos;achat et ancienneté (mois actifs sur la période)
          </CardDescription>
        </CardHeader>
        <CardContent>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>#</TableHead>
                <TableHead>Client</TableHead>
                <TableHead>Pays</TableHead>
                <TableHead>Région</TableHead>
                {SORTS.map(({ key, label }) => (
                  <TableHead key={key} className="text-right">
                    <Link
                      href={key === "revenue" ? "/customers" : `/customers?sort=${key}`}
                      className={cn(
                        "inline-flex items-center gap-1 hover:text-foreground",
                        sort === key && "font-semibold text-foreground",
                      )}
                    >
                      {label}
                      {sort === key && <ArrowDown className="h-3 w-3" />}
                    </Link>
                  </TableHead>
                ))}
              </TableRow>
            </TableHeader>
            <TableBody>
              {customers.map((c, i) => (
                <TableRow key={c.customer_no}>
                  <TableCell className="text-muted-foreground">{i + 1}</TableCell>
                  <TableCell className="font-mono text-sm font-medium">{c.customer_no}</TableCell>
                  <TableCell>{c.country}</TableCell>
                  <TableCell className="text-muted-foreground">{c.region}</TableCell>
                  <TableCell className="text-right tabular-nums">{fmtMoney(c.revenue)}</TableCell>
                  <TableCell className="text-right tabular-nums">{fmtInt(c.orders)}</TableCell>
                  <TableCell className="text-right tabular-nums">{fmtMoney(c.avg_basket)}</TableCell>
                  <TableCell className="text-right tabular-nums">{fmtInt(c.active_months)}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </CardContent>
      </Card>
    </div>
  );
}
