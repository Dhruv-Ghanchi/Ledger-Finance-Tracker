import React, { useMemo } from "react";
import { formatINR, MONTH_LABELS_SHORT } from "@/lib/format";
import { fyLabel, fyMonths } from "@/lib/fy";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Skeleton } from "@/components/ui/skeleton";
import { ProgressRing } from "@/components/ui/progress-ring";
import { useCountUp } from "@/lib/motion";

export default function YearlySummaryTab({ yearly, fyStart, loading = false }) {
  const rows = yearly?.rows || [];
  const totals = yearly?.totals || {};

  const pIncome = useCountUp(totals.personal_income || 0);
  const pExpense = useCountUp(totals.personal_expense || 0);
  const pNet = useCountUp(totals.personal_net || 0);
  const bIncome = useCountUp(totals.business_income || 0);
  const bExpense = useCountUp(totals.business_expense || 0);
  const bNet = useCountUp(totals.business_net || 0);
  const totalNet = useCountUp(totals.total_net || 0);

  const fyProgress = useMemo(() => {
    const months = fyMonths(fyStart);
    const now = new Date();
    const curIdx = months.findIndex(
      (m) => m.year === now.getFullYear() && m.month === now.getMonth() + 1
    );
    if (curIdx >= 0) return (curIdx + 1) / 12;
    const end = new Date(fyStart + 1, 2, 31);
    return now > end ? 1 : 0;
  }, [fyStart]);

  if (loading) {
    return (
      <div className="space-y-3" aria-busy="true">
        <Skeleton className="h-7 w-44" />
        <Skeleton className="h-[360px] w-full rounded-md" />
      </div>
    );
  }

  return (
    <div className="animate-in fade-in slide-in-from-bottom-2 duration-300 delay-100 fill-mode-both">
      <div className="flex items-center justify-between mb-5 gap-4">
        <div>
          <div className="overline mb-1">Yearly Summary</div>
          <h3 className="font-display text-2xl font-semibold tracking-tight">{fyLabel(fyStart)}</h3>
        </div>
        <div className="flex items-center gap-2.5 text-xs font-mono text-muted-foreground">
          <ProgressRing
            progress={fyProgress}
            size={38}
            strokeWidth={3.5}
            color="hsl(var(--personal))"
            label={`${Math.round(fyProgress * 100)}%`}
          />
          <span className="hidden sm:inline">FY Elapsed</span>
        </div>
      </div>

      <div className="bg-card border border-border rounded-md overflow-hidden depth-e1 hover-lift overflow-x-auto w-full scrollbar-none" data-testid="yearly-summary">
        <Table className="data-table">
          <TableHeader>
            <TableRow className="hover:bg-transparent">
              <TableHead className="w-[120px]">Month</TableHead>
              <TableHead className="text-right text-personal">Personal Income</TableHead>
              <TableHead className="text-right text-personal">Personal Expense</TableHead>
              <TableHead className="text-right text-personal">Personal Net</TableHead>
              <TableHead className="text-right text-[#B45309]">Business Income</TableHead>
              <TableHead className="text-right text-[#B45309]">Business Expense</TableHead>
              <TableHead className="text-right text-[#B45309]">Business Net</TableHead>
              <TableHead className="text-right">Total Net</TableHead>
            </TableRow>
          </TableHeader>
          <TableBody>
            {rows.map((r) => (
              <TableRow key={`${r.year}-${r.month}`} className="hover:bg-muted/40">
                <TableCell className="font-mono text-xs">
                  {MONTH_LABELS_SHORT[r.month - 1]} {String(r.year).slice(-2)}
                </TableCell>
                <TableCell className="text-right font-mono tabular text-xs text-income">
                  {r.personal_income ? formatINR(r.personal_income) : "—"}
                </TableCell>
                <TableCell className="text-right font-mono tabular text-xs text-destructive">
                  {r.personal_expense ? formatINR(r.personal_expense) : "—"}
                </TableCell>
                <TableCell className="text-right font-mono tabular text-xs text-foreground">
                  {r.personal_income || r.personal_expense ? formatINR(r.personal_net, { sign: true }) : "—"}
                </TableCell>
                <TableCell className="text-right font-mono tabular text-xs text-income">
                  {r.business_income ? formatINR(r.business_income) : "—"}
                </TableCell>
                <TableCell className="text-right font-mono tabular text-xs text-destructive">
                  {r.business_expense ? formatINR(r.business_expense) : "—"}
                </TableCell>
                <TableCell className="text-right font-mono tabular text-xs text-foreground">
                  {r.business_income || r.business_expense ? formatINR(r.business_net, { sign: true }) : "—"}
                </TableCell>
                <TableCell className="text-right font-mono tabular text-xs font-semibold text-foreground">
                  {r.total_income || r.total_expense ? formatINR(r.total_net, { sign: true }) : "—"}
                </TableCell>
              </TableRow>
            ))}
            <TableRow className="bg-muted/50 hover:bg-muted/50">
              <TableCell className="font-display font-semibold text-sm">FY Total</TableCell>
              <TableCell className="text-right font-mono tabular text-xs font-semibold text-income">
                {formatINR(pIncome)}
              </TableCell>
              <TableCell className="text-right font-mono tabular text-xs font-semibold text-destructive">
                {formatINR(pExpense)}
              </TableCell>
              <TableCell className="text-right font-mono tabular text-xs font-semibold text-foreground">
                {formatINR(pNet, { sign: true })}
              </TableCell>
              <TableCell className="text-right font-mono tabular text-xs font-semibold text-income">
                {formatINR(bIncome)}
              </TableCell>
              <TableCell className="text-right font-mono tabular text-xs font-semibold text-destructive">
                {formatINR(bExpense)}
              </TableCell>
              <TableCell className="text-right font-mono tabular text-xs font-semibold text-foreground">
                {formatINR(bNet, { sign: true })}
              </TableCell>
              <TableCell className="text-right font-mono tabular text-sm font-bold text-foreground">
                {formatINR(totalNet, { sign: true })}
              </TableCell>
            </TableRow>
          </TableBody>
        </Table>
      </div>
    </div>
  );
}
