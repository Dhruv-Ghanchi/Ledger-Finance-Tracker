import React, { useEffect, useMemo, useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Button } from "@/components/ui/button";
import { ProgressRing } from "@/components/ui/progress-ring";
import { EmptyState } from "@/components/EmptyState";
import { Plus, Trash2, Edit2, CheckCircle } from "lucide-react";
import { format } from "date-fns";
import { formatINR } from "@/lib/format";
import { snappy } from "@/lib/motion";

function usePointerCoarse() {
  const [coarse, setCoarse] = useState(() => {
    if (typeof window === "undefined" || typeof window.matchMedia !== "function") return false;
    return window.matchMedia("(pointer: coarse)").matches;
  });

  useEffect(() => {
    if (typeof window === "undefined" || typeof window.matchMedia !== "function") return undefined;
    const mq = window.matchMedia("(pointer: coarse)");
    const update = () => setCoarse(mq.matches);
    update();
    if (typeof mq.addEventListener === "function") {
      mq.addEventListener("change", update);
      return () => mq.removeEventListener("change", update);
    }
    mq.addListener?.(update);
    return () => mq.removeListener?.(update);
  }, []);

  return coarse;
}

export default function DebtsTab({ debts = [], onAdd, onEdit, onDelete, onSettle }) {
  const shouldReduceMotion = useReducedMotion();
  const isCoarse = usePointerCoarse();

  const pendingDebts = debts.filter((d) => d.status === "pending");
  const toCollect = pendingDebts.filter((d) => d.type === "to_collect");
  const toPay = pendingDebts.filter((d) => d.type === "to_pay");

  // Settlement progress per person (settled / total across all IOUs for that person)
  const personProgress = useMemo(() => {
    const map = {};
    debts.forEach((d) => {
      const key = (d.person_name || "").trim().toLowerCase();
      if (!key) return;
      if (!map[key]) map[key] = { total: 0, settled: 0 };
      const amt = Number(d.amount || 0);
      map[key].total += amt;
      if (d.status !== "pending") {
        map[key].settled += amt;
      }
    });
    return map;
  }, [debts]);

  const renderDebtCard = (debt, isCollect, idx) => {
    const key = (debt.person_name || "").trim().toLowerCase();
    const stats = personProgress[key];
    const progress = stats && stats.total > 0 ? stats.settled / stats.total : 0;
    const pct = Math.round(progress * 100);
    const ringColor = isCollect ? "hsl(var(--income))" : "hsl(var(--business))";

    return (
      <motion.div
        key={debt.id}
        layout={!shouldReduceMotion}
        initial={shouldReduceMotion ? false : { opacity: 0, y: 8 }}
        animate={{ opacity: 1, y: 0 }}
        exit={shouldReduceMotion ? undefined : { opacity: 0, height: 0, marginBottom: 0 }}
        transition={
          shouldReduceMotion
            ? { duration: 0 }
            : { ...snappy, delay: Math.min(idx, 10) * 0.03 }
        }
        drag={isCoarse ? "x" : false}
        dragConstraints={{ left: -120, right: 120 }}
        dragElastic={0.2}
        dragSnapToOrigin
        onDragEnd={(event, info) => {
          if (!isCoarse) return;
          const width = event?.target?.offsetWidth || 320;
          if (info.offset.x < -width * 0.35) {
            onDelete(debt);
          } else if (info.offset.x > width * 0.35) {
            onEdit(debt);
          }
        }}
        className="p-4 rounded-xl border border-border bg-card depth-e1 hover-lift flex flex-wrap gap-3 justify-between items-center group"
      >
        <div className="flex items-center gap-3 min-w-0">
          <ProgressRing
            progress={progress}
            size={38}
            strokeWidth={3.5}
            color={ringColor}
            label={`${pct}%`}
          />
          <div className="min-w-0">
            <h4 className="font-semibold text-lg truncate">{debt.person_name}</h4>
            <div className="flex flex-wrap gap-x-4 gap-y-1 text-sm text-muted-foreground mt-1">
              <span>Expected: {format(new Date(debt.expected_date), "MMM d, yyyy")}</span>
              {debt.note && (
                <span className="truncate max-w-[200px] border-l border-border pl-4">{debt.note}</span>
              )}
            </div>
          </div>
        </div>
        <div className="flex items-center gap-4 sm:gap-6 ml-auto">
          <div className={`font-mono tabular font-bold text-xl ${isCollect ? "text-income" : "text-destructive"}`}>
            {isCollect ? "+" : "-"}
            {formatINR(debt.amount)}
          </div>
          <div className="flex items-center gap-1 opacity-100 [@media(hover:hover)]:sm:opacity-0 [@media(hover:hover)]:sm:group-hover:opacity-100 [@media(hover:hover)]:sm:group-focus-within:opacity-100 transition-opacity">
            <Button
              variant="ghost"
              size="icon"
              aria-label={`Settle IOU with ${debt.person_name}`}
              onClick={() => onSettle(debt)}
              className="h-11 w-11 sm:h-9 sm:w-9 text-income hover:text-income/80 hover:bg-income/10"
            >
              <CheckCircle className="w-5 h-5" />
            </Button>
            <Button
              variant="ghost"
              size="icon"
              aria-label={`Edit IOU with ${debt.person_name}`}
              onClick={() => onEdit(debt)}
              className="h-11 w-11 sm:h-9 sm:w-9"
            >
              <Edit2 className="w-4 h-4" />
            </Button>
            <Button
              variant="ghost"
              size="icon"
              aria-label={`Delete IOU with ${debt.person_name}`}
              onClick={() => onDelete(debt)}
              className="h-11 w-11 sm:h-9 sm:w-9 text-destructive hover:text-destructive/80 hover:bg-destructive/10"
            >
              <Trash2 className="w-4 h-4" />
            </Button>
          </div>
        </div>
      </motion.div>
    );
  };

  return (
    <div className="space-y-8 animate-in fade-in slide-in-from-bottom-2 duration-500">
      <div className="flex justify-between items-center">
        <h2 className="text-2xl font-display font-semibold">IOUs & Debts</h2>
        <Button onClick={onAdd} className="bg-primary text-primary-foreground hover:bg-primary/90">
          <Plus className="w-4 h-4 mr-2" /> Add IOU
        </Button>
      </div>

      {pendingDebts.length === 0 ? (
        <EmptyState
          variant="ious"
          title="Nobody owes anybody. Nice."
          prompt="Track money you lent out or need to pay back."
          actionLabel="Add IOU"
          onAction={onAdd}
        />
      ) : (
        <div className="grid md:grid-cols-2 gap-8">
          <div className="space-y-4">
            <h3 className="text-lg font-semibold flex items-center gap-2 text-income">
              Money to Collect
              <span className="text-xs font-mono tabular bg-income/10 text-income px-2 py-1 rounded-full">
                {toCollect.length}
              </span>
            </h3>
            {toCollect.length === 0 ? (
              <div className="p-8 text-center text-muted-foreground border border-dashed rounded-xl text-sm">
                No pending collections
              </div>
            ) : (
              <div className="space-y-3">
                <AnimatePresence initial={false}>
                  {toCollect.map((d, i) => renderDebtCard(d, true, i))}
                </AnimatePresence>
              </div>
            )}
          </div>

          <div className="space-y-4">
            <h3 className="text-lg font-semibold flex items-center gap-2 text-destructive">
              Money to Pay
              <span className="text-xs font-mono tabular bg-destructive/10 text-destructive px-2 py-1 rounded-full">
                {toPay.length}
              </span>
            </h3>
            {toPay.length === 0 ? (
              <div className="p-8 text-center text-muted-foreground border border-dashed rounded-xl text-sm">
                No pending payments
              </div>
            ) : (
              <div className="space-y-3">
                <AnimatePresence initial={false}>
                  {toPay.map((d, i) => renderDebtCard(d, false, i))}
                </AnimatePresence>
              </div>
            )}
          </div>
        </div>
      )}
    </div>
  );
}
