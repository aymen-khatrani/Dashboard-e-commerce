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
import type { MonthlyRevenue } from "@/lib/queries";
import { fmtMoney, fmtMoneyCompact, fmtMonth, fmtPct } from "@/lib/format";

export function MonthlyRevenueChart({ data }: { data: MonthlyRevenue[] }) {
  return (
    <ResponsiveContainer width="100%" height={320}>
      <BarChart data={data} margin={{ top: 8, right: 8, left: 8, bottom: 0 }}>
        <CartesianGrid strokeDasharray="3 3" className="stroke-muted" />
        <XAxis dataKey="month" tickFormatter={fmtMonth} tick={{ fontSize: 12 }} />
        <YAxis
          tickFormatter={(v: number) => fmtMoneyCompact(v)}
          tick={{ fontSize: 12 }}
          width={70}
        />
        <Tooltip
          labelFormatter={(label) => fmtMonth(String(label))}
          content={({ active, payload, label }) => {
            if (!active || !payload?.length) return null;
            const row = payload[0].payload as MonthlyRevenue;
            return (
              <div className="rounded-md border bg-background p-3 text-sm shadow-md">
                <p className="font-medium">{fmtMonth(String(label))}</p>
                <p>CA brut : {fmtMoney(row.gross)}</p>
                <p>Annulations : {fmtMoney(row.cancelled)}</p>
                <p>Croissance MoM : {fmtPct(row.mom_pct)}</p>
              </div>
            );
          }}
        />
        <Bar dataKey="gross" fill="var(--chart-1, #2563eb)" radius={[4, 4, 0, 0]} />
      </BarChart>
    </ResponsiveContainer>
  );
}
