import Link from "next/link";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import {
  getParentCategories,
  getTopProducts,
  type ProductSort,
} from "@/lib/queries";
import { fmtInt, fmtMoney } from "@/lib/format";
import { cn } from "@/lib/utils";
import { ArrowDown } from "lucide-react";

const SORTS: { key: ProductSort; label: string }[] = [
  { key: "revenue", label: "CA brut" },
  { key: "units", label: "Unités" },
  { key: "orders", label: "Commandes" },
];

export default async function ProductsPage({
  searchParams,
}: {
  searchParams: Promise<{ category?: string; sort?: string }>;
}) {
  const params = await searchParams;
  const sort: ProductSort = (["revenue", "units", "orders"] as const).includes(
    params.sort as ProductSort,
  )
    ? (params.sort as ProductSort)
    : "revenue";
  const category = params.category;

  const [categories, products] = await Promise.all([
    getParentCategories(),
    getTopProducts(category, sort),
  ]);

  const href = (overrides: { category?: string; sort?: string }) => {
    const q = new URLSearchParams();
    const cat = "category" in overrides ? overrides.category : category;
    const srt = overrides.sort ?? sort;
    if (cat) q.set("category", cat);
    if (srt !== "revenue") q.set("sort", srt);
    const qs = q.toString();
    return qs ? `/products?${qs}` : "/products";
  };

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold">Top produits</h1>
        <p className="text-sm text-muted-foreground">
          Top 50 issu de mv_revenue_by_product — filtre par catégorie parente, tri par colonne
        </p>
      </div>

      <div className="flex flex-wrap gap-2">
        <Link href={href({ category: undefined })}>
          <Badge variant={!category ? "default" : "outline"}>Toutes catégories</Badge>
        </Link>
        {categories.map((c) => (
          <Link key={c} href={href({ category: c })}>
            <Badge variant={category === c ? "default" : "outline"}>{c}</Badge>
          </Link>
        ))}
      </div>

      <Card>
        <CardHeader>
          <CardTitle>
            {category ? `Catégorie « ${category} »` : "Toutes catégories"}
          </CardTitle>
          <CardDescription>{products.length} produits affichés</CardDescription>
        </CardHeader>
        <CardContent>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>#</TableHead>
                <TableHead>Produit</TableHead>
                <TableHead>Sous-catégorie</TableHead>
                {SORTS.map(({ key, label }) => (
                  <TableHead key={key} className="text-right">
                    <Link
                      href={href({ sort: key })}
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
              {products.map((p, i) => (
                <TableRow key={p.product_no}>
                  <TableCell className="text-muted-foreground">{i + 1}</TableCell>
                  <TableCell className="max-w-xs truncate font-medium" title={p.product_name}>
                    {p.product_name}
                  </TableCell>
                  <TableCell className="text-muted-foreground">{p.category}</TableCell>
                  <TableCell className="text-right tabular-nums">{fmtMoney(p.revenue)}</TableCell>
                  <TableCell className="text-right tabular-nums">{fmtInt(p.units)}</TableCell>
                  <TableCell className="text-right tabular-nums">{fmtInt(p.orders)}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </CardContent>
      </Card>
    </div>
  );
}
