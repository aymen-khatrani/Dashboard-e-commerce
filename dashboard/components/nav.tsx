"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { cn } from "@/lib/utils";
import {
  LayoutDashboard,
  TrendingUp,
  Package,
  Users,
  ShieldAlert,
} from "lucide-react";

const links = [
  { href: "/", label: "Vue exécutive", icon: LayoutDashboard },
  { href: "/revenue", label: "Reporting CA", icon: TrendingUp },
  { href: "/products", label: "Produits", icon: Package },
  { href: "/customers", label: "Clients", icon: Users },
  { href: "/quality", label: "Qualité & anomalies", icon: ShieldAlert },
];

export function Nav() {
  const pathname = usePathname();
  return (
    <nav className="flex flex-col gap-1 p-3">
      {links.map(({ href, label, icon: Icon }) => {
        const active = pathname === href;
        return (
          <Link
            key={href}
            href={href}
            className={cn(
              "flex items-center gap-3 rounded-md px-3 py-2 text-sm font-medium transition-colors",
              active
                ? "bg-primary text-primary-foreground"
                : "text-muted-foreground hover:bg-muted hover:text-foreground",
            )}
          >
            <Icon className="h-4 w-4 shrink-0" />
            {label}
          </Link>
        );
      })}
    </nav>
  );
}
