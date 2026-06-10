import type { Metadata } from "next";
import { Geist, Geist_Mono } from "next/font/google";
import "./globals.css";
import { Nav } from "@/components/nav";
import { Database } from "lucide-react";

const geistSans = Geist({
  variable: "--font-geist-sans",
  subsets: ["latin"],
});

const geistMono = Geist_Mono({
  variable: "--font-geist-mono",
  subsets: ["latin"],
});

export const metadata: Metadata = {
  title: "Analytique e-commerce — PostgreSQL",
  description:
    "Dashboard de reporting et de monitoring qualité sur un socle analytique PostgreSQL (536k lignes, PL/pgSQL, vues matérialisées).",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html
      lang="fr"
      className={`${geistSans.variable} ${geistMono.variable} h-full antialiased`}
    >
      <body className="min-h-full">
        <div className="flex min-h-screen">
          <aside className="hidden w-64 shrink-0 flex-col border-r bg-muted/30 md:flex">
            <div className="flex items-center gap-2 border-b px-5 py-4">
              <Database className="h-5 w-5 text-primary" />
              <div>
                <p className="text-sm font-semibold leading-tight">
                  Analytique e-commerce
                </p>
                <p className="text-xs text-muted-foreground">
                  PostgreSQL · PL/pgSQL
                </p>
              </div>
            </div>
            <Nav />
            <div className="mt-auto border-t px-5 py-4 text-xs text-muted-foreground">
              536 350 lignes · 23 204 transactions
              <br />
              Vues matérialisées + contrôles qualité
            </div>
          </aside>
          <main className="min-w-0 flex-1 bg-background">
            <div className="mx-auto max-w-6xl p-6 md:p-8">{children}</div>
          </main>
        </div>
      </body>
    </html>
  );
}
