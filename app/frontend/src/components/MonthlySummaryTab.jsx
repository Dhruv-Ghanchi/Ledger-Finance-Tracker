import React from "react";
import { formatINR, MONTH_LABELS_LONG } from "@/lib/format";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Skeleton } from "@/components/ui/skeleton";
import { useCountUp } from "@/lib/motion";

function ScopePanel({ title, tone, data }) {
  const income = data?.income || 0;
  const expense = data?.expense || 0;
  const net = income - expense;
  const animatedIncome = useCountUp(income);
  const animatedExpense = useCountUp(expense);
  const animatedNet = useCountUp(net);

  const byCat = Object.entries(data?.by_category || {})
    .map(([name, v]) => ({
      name,
      income: v.income || 0,
      expense: v.expense || 0,
      net: (v.income || 0) - (v.expense || 0),
    }))
    .sort((a, b) => (b.income + b.expense) - (a.income + a.expense));

  const accent = tone === "personal" ? "border-l-[3px] border-personal" : "border-l-[3px] border-business";
  const label = tone === "personal" ? "text-personal" : "text-[#B45309]";

  return (
    <div className={`bg-card border border-border rounded-md depth-e1 hover-lift animate-in fade-in slide-in-from-bottom-2 duration-300 ${accent}`}>
      <div className="p-4 sm:p-6 sm:pb-4">
        <div className={`overline ${label}`}>{title}</div>
        <div className="grid grid-cols-3 gap-3 sm:gap-4 mt-3">
          <div>
            <div className="text-[11px] text-muted-foreground uppercase tracking-widest">Income</div>
            <div className="min-w-0 truncate font-mono tabular text-base sm:text-lg font-semibold text-income mt-1">
              {formatINR(animatedIncome)}
            </div>
          </div>
          <div>
            <div className="text-[11px] text-muted-foreground uppercase tracking-widest">Expense</div>
            <div className="min-w-0 truncate font-mono tabular text-base sm:text-lg font-semibold text-destructive mt-1">
              {formatINR(animatedExpense)}
            </div>
          </div>
          <div>
            <div className="text-[11px] text-muted-foreground uppercase tracking-widest">Net</div>
            <div className="min-w-0 truncate font-mono tabular text-base sm:text-lg font-semibold text-foreground mt-1">
              {formatINR(animatedNet, { sign: true })}
            </div>
          </div>
        </div>
      </div>
      <div className="border-t border-border overflow-x-auto w-full">
        {byCat.length === 0 ? (
          <div className="p-4 sm:p-6 text-xs text-muted-foreground">No entries.</div>
        ) : (
          <Table className="data-table">
            <TableHeader>
              <TableRow className="hover:bg-transparent">
                <TableHead>Category</TableHead>
                <TableHead className="text-right">Income</TableHead>
                <TableHead className="text-right">Expense</TableHead>
                <TableHead className="text-right">Net</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {byCat.map((c) => (
                <TableRow key={c.name} className="hover:bg-muted/40">
                  <TableCell className="text-sm">{c.name}</TableCell>
                  <TableCell className="text-right font-mono tabular text-xs text-income">
                    {c.income ? formatINR(c.income) : "—"}
                  </TableCell>
                  <TableCell className="text-right font-mono tabular text-xs text-destructive">
                    {c.expense ? formatINR(c.expense) : "—"}
                  </TableCell>
                  <TableCell className="text-right font-mono tabular text-xs text-foreground">
                    {formatINR(c.net, { sign: true })}
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        )}
      </div>
    </div>
  );
}

export default function MonthlySummaryTab({ monthly, year, month, loading = false }) {
  if (loading) {
    return (
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-4" aria-busy="true">
        <Skeleton className="h-[280px] rounded-md" />
        <Skeleton className="h-[280px] rounded-md" />
      </div>
    );
  }

  return (
    <div>
      <div className="overline mb-1">Monthly Summary</div>
      <h3 className="font-display text-2xl font-semibold tracking-tight mb-5">
        {MONTH_LABELS_LONG[month - 1]} {year}
      </h3>
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-4" data-testid="monthly-summary">
        <ScopePanel title="Personal" tone="personal" data={monthly?.personal} />
        <ScopePanel title="Business" tone="business" data={monthly?.business} />
      </div>
    </div>
  );
}
