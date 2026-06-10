"use client";

import {
  BarChart,
  Bar,
  XAxis,
  YAxis,
  CartesianGrid,
  Tooltip,
  ResponsiveContainer,
} from "recharts";
import { fmtMoney, fmtMoneyCompact } from "@/lib/format";

export type RegionDatum = { region: string; revenue: number };

export function RegionChart({ data }: { data: RegionDatum[] }) {
  return (
    <ResponsiveContainer width="100%" height={300}>
      <BarChart
        data={data}
        layout="vertical"
        margin={{ top: 8, right: 16, left: 8, bottom: 0 }}
      >
        <CartesianGrid strokeDasharray="3 3" className="stroke-muted" horizontal={false} />
        <XAxis
          type="number"
          tickFormatter={(v: number) => fmtMoneyCompact(v)}
          tick={{ fontSize: 12 }}
        />
        <YAxis type="category" dataKey="region" width={130} tick={{ fontSize: 12 }} />
        <Tooltip formatter={(value) => [fmtMoney(Number(value)), "CA brut"]} />
        <Bar dataKey="revenue" fill="var(--chart-3, #0d9488)" radius={[0, 4, 4, 0]} />
      </BarChart>
    </ResponsiveContainer>
  );
}
