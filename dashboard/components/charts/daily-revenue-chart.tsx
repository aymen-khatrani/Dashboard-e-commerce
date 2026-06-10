"use client";

import {
  ComposedChart,
  Area,
  Line,
  XAxis,
  YAxis,
  CartesianGrid,
  Tooltip,
  ResponsiveContainer,
} from "recharts";
import type { DailyRevenue } from "@/lib/queries";
import { fmtDay, fmtMoney, fmtMoneyCompact, fmtMonth } from "@/lib/format";

export function DailyRevenueChart({ data }: { data: DailyRevenue[] }) {
  return (
    <ResponsiveContainer width="100%" height={340}>
      <ComposedChart data={data} margin={{ top: 8, right: 8, left: 8, bottom: 0 }}>
        <CartesianGrid strokeDasharray="3 3" className="stroke-muted" />
        <XAxis
          dataKey="date"
          tickFormatter={fmtMonth}
          minTickGap={40}
          tick={{ fontSize: 12 }}
        />
        <YAxis
          tickFormatter={(v: number) => fmtMoneyCompact(v)}
          tick={{ fontSize: 12 }}
          width={70}
        />
        <Tooltip
          labelFormatter={(label) => fmtDay(String(label))}
          formatter={(value, name) => [
            fmtMoney(Number(value)),
            name === "gross" ? "CA brut" : "Moyenne mobile 7 j",
          ]}
        />
        <Area
          type="monotone"
          dataKey="gross"
          stroke="var(--chart-1, #2563eb)"
          fill="var(--chart-1, #2563eb)"
          fillOpacity={0.12}
          strokeWidth={1.5}
        />
        <Line
          type="monotone"
          dataKey="ma7"
          stroke="var(--chart-2, #dc2626)"
          strokeWidth={2}
          strokeDasharray="6 3"
          dot={false}
        />
      </ComposedChart>
    </ResponsiveContainer>
  );
}
