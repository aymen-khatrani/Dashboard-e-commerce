import postgres from "postgres";

declare global {
  // évite d'ouvrir un pool par hot-reload en dev
  var __sql: ReturnType<typeof postgres> | undefined;
}

const url = process.env.DATABASE_URL;
if (!url) throw new Error("DATABASE_URL manquante (cf. .env.local)");

const isLocal = /localhost|127\.0\.0\.1/.test(url);

export const sql =
  globalThis.__sql ??
  postgres(url, {
    ssl: isLocal ? false : "require",
    max: 5,
    idle_timeout: 20,
    // compat PgBouncer (pooler Neon) : pas de prepared statements nommés
    prepare: false,
  });

if (process.env.NODE_ENV !== "production") globalThis.__sql = sql;
