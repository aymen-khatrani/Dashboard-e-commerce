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
import { getOpenIssues, getQualityRules } from "@/lib/queries";
import { fmtDateTime, fmtInt } from "@/lib/format";

function SeverityBadge({ severity }: { severity: "info" | "warning" | "critical" }) {
  if (severity === "critical") return <Badge variant="destructive">critical</Badge>;
  if (severity === "warning")
    return (
      <Badge className="bg-amber-100 text-amber-900 hover:bg-amber-100 dark:bg-amber-950 dark:text-amber-200">
        warning
      </Badge>
    );
  return <Badge variant="secondary">info</Badge>;
}

export default async function QualityPage({
  searchParams,
}: {
  searchParams: Promise<{ rule?: string }>;
}) {
  const params = await searchParams;
  const [rules, issues] = await Promise.all([
    getQualityRules(),
    getOpenIssues(params.rule),
  ]);

  const totalOpen = rules.reduce((s, r) => s + r.open_issues, 0);

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold">Qualité &amp; anomalies</h1>
        <p className="text-sm text-muted-foreground">
          Contrôles automatisés PL/pgSQL (triggers + batch quotidien) — {fmtInt(totalOpen)}{" "}
          anomalies ouvertes
        </p>
      </div>

      <Card>
        <CardHeader>
          <CardTitle>Règles de contrôle</CardTitle>
          <CardDescription>
            Paramétrées dans quality_rules : seuil, sévérité et stratégie modifiables par simple
            UPDATE, sans toucher au code des triggers
          </CardDescription>
        </CardHeader>
        <CardContent>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>Règle</TableHead>
                <TableHead>Description</TableHead>
                <TableHead>Sévérité</TableHead>
                <TableHead className="text-right">Seuil</TableHead>
                <TableHead>Stratégie</TableHead>
                <TableHead className="text-right">Anomalies ouvertes</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {rules.map((r) => (
                <TableRow key={r.rule_code}>
                  <TableCell>
                    <Link
                      href={r.open_issues > 0 ? `/quality?rule=${r.rule_code}` : "/quality"}
                      className="font-mono text-sm font-medium underline-offset-2 hover:underline"
                    >
                      {r.rule_code}
                    </Link>
                  </TableCell>
                  <TableCell className="max-w-sm text-muted-foreground">{r.description}</TableCell>
                  <TableCell>
                    <SeverityBadge severity={r.severity} />
                  </TableCell>
                  <TableCell className="text-right tabular-nums">
                    {r.threshold ?? "—"}
                  </TableCell>
                  <TableCell>
                    {r.is_blocking ? (
                      <Badge variant="destructive">bloquant</Badge>
                    ) : (
                      <Badge variant="outline">journalisé</Badge>
                    )}
                  </TableCell>
                  <TableCell className="text-right font-semibold tabular-nums">
                    {fmtInt(r.open_issues)}
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>
            Anomalies ouvertes{params.rule ? ` — ${params.rule}` : ""}
          </CardTitle>
          <CardDescription>
            100 plus récentes issues de quality_issues
            {params.rule ? (
              <>
                {" — "}
                <Link href="/quality" className="underline underline-offset-2">
                  retirer le filtre
                </Link>
              </>
            ) : null}
          </CardDescription>
        </CardHeader>
        <CardContent>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>Détection</TableHead>
                <TableHead>Règle</TableHead>
                <TableHead>Sévérité</TableHead>
                <TableHead>Table</TableHead>
                <TableHead>Clé</TableHead>
                <TableHead>Détails</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {issues.map((issue) => (
                <TableRow key={issue.issue_id}>
                  <TableCell className="whitespace-nowrap tabular-nums">
                    {fmtDateTime(issue.detected_at)}
                  </TableCell>
                  <TableCell className="font-mono text-xs">{issue.rule_code}</TableCell>
                  <TableCell>
                    <SeverityBadge severity={issue.severity} />
                  </TableCell>
                  <TableCell className="font-mono text-xs text-muted-foreground">
                    {issue.source_table}
                  </TableCell>
                  <TableCell className="max-w-40 truncate font-mono text-xs" title={issue.record_key ?? ""}>
                    {issue.record_key}
                  </TableCell>
                  <TableCell>
                    <details>
                      <summary className="cursor-pointer text-xs text-muted-foreground hover:text-foreground">
                        JSON
                      </summary>
                      <pre className="mt-1 max-w-md overflow-x-auto rounded bg-muted p-2 text-xs">
                        {JSON.stringify(issue.details, null, 2)}
                      </pre>
                    </details>
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </CardContent>
      </Card>
    </div>
  );
}
