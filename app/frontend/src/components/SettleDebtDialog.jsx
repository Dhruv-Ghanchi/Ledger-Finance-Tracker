import React, { useState, useMemo, useEffect } from "react";
import { motion, useReducedMotion } from "framer-motion";
import {
  ResponsiveDialog,
  ResponsiveDialogContent,
  ResponsiveDialogHeader,
  ResponsiveDialogTitle,
  ResponsiveDialogDescription,
} from "@/components/ui/responsive-dialog";
import { Button } from "@/components/ui/button";
import { MorphButton } from "@/components/ui/morph-button";
import { Label } from "@/components/ui/label";
import { useAuth } from "@/context/AuthContext";
import { hasPremiumAccess } from "@/lib/premium";
import { snappy } from "@/lib/motion";
import { formatINR } from "@/lib/format";

export default function SettleDebtDialog({ open, onOpenChange, debt, onConfirm, categories = [] }) {
  const { dbUser } = useAuth();
  const isFreeUser = !hasPremiumAccess(dbUser);
  const shouldReduceMotion = useReducedMotion();
  const [scope, setScope] = useState("personal");
  const [category, setCategory] = useState("");
  const [error, setError] = useState(null);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    if (open) {
      setCategory("");
      setError(null);
      setBusy(false);
    }
  }, [open]);

  const relevantCategories = useMemo(() => {
    const type = debt?.type === "to_pay" ? "expense" : "income";
    const uniqueNames = new Set();
    return categories
      .filter((c) => c.type === type)
      .filter((c) => !isFreeUser || c.is_preset)
      .filter((c) => {
        if (uniqueNames.has(c.name)) return false;
        uniqueNames.add(c.name);
        return true;
      })
      .sort((a, b) => a.name.localeCompare(b.name));
  }, [categories, isFreeUser, debt]);

  const handleSubmit = async (e) => {
    e.preventDefault();
    if (!category) {
      setError("Choose a category");
      return;
    }
    setBusy(true);
    try {
      await onConfirm(debt.id, { scope, category });
    } finally {
      setBusy(false);
    }
  };

  if (!debt) return null;

  return (
    <ResponsiveDialog open={open} onOpenChange={onOpenChange}>
      <ResponsiveDialogContent className="sm:max-w-[440px]">
        <ResponsiveDialogHeader>
          <ResponsiveDialogTitle className="font-display text-2xl">Settle IOU</ResponsiveDialogTitle>
          <ResponsiveDialogDescription>
            This will mark the IOU with <strong>{debt.person_name}</strong> as settled and create an{" "}
            {debt.type === "to_pay" ? "Expense" : "Income"} entry for{" "}
            <span className="font-mono font-semibold">{formatINR(debt.amount)}</span>.
          </ResponsiveDialogDescription>
        </ResponsiveDialogHeader>
        <form onSubmit={handleSubmit} className="space-y-4 mt-2">
          <div className="space-y-1.5">
            <Label className="overline">Scope</Label>
            <div className="grid grid-cols-2 gap-1 p-1 rounded-md bg-muted border border-border">
              {[
                { id: "personal", label: "Personal" },
                { id: "business", label: "Business" },
              ].map((s) => {
                const active = scope === s.id;
                return (
                  <button
                    key={s.id}
                    type="button"
                    onClick={() => setScope(s.id)}
                    className={`relative h-9 rounded-sm text-xs font-semibold transition-colors ${
                      active
                        ? "text-primary-foreground"
                        : s.id === "personal"
                        ? "text-personal"
                        : "text-[#B45309]"
                    }`}
                  >
                    {active && (
                      <motion.span
                        layoutId="settle-scope-pill"
                        transition={shouldReduceMotion ? { duration: 0 } : snappy}
                        className={`absolute inset-0 rounded-sm ${
                          s.id === "personal" ? "bg-personal" : "bg-business"
                        }`}
                      />
                    )}
                    <span className="relative z-10">{s.label}</span>
                  </button>
                );
              })}
            </div>
          </div>

          <div className="space-y-1.5">
            <Label className="overline">Category</Label>
            <div className="flex flex-wrap gap-2 max-h-44 overflow-y-auto pt-1">
              {relevantCategories.map((c) => {
                const selected = category === c.name;
                return (
                  <button
                    key={c.name}
                    type="button"
                    onClick={() => {
                      setCategory(c.name);
                      setError(null);
                    }}
                    className={`px-3 py-1.5 rounded-full border text-xs font-medium transition-colors ${
                      selected
                        ? scope === "personal"
                          ? "bg-personal text-primary-foreground border-personal"
                          : "bg-business text-primary-foreground border-business"
                        : "bg-card border-border hover:border-foreground/40"
                    }`}
                  >
                    {c.name}
                  </button>
                );
              })}
            </div>
            {error && <p className="text-xs text-destructive animate-shake">{error}</p>}
          </div>

          <div className="flex justify-end gap-3 pt-2">
            <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>
              Cancel
            </Button>
            <MorphButton type="submit" status={busy ? "busy" : "idle"} busyLabel="Settling…">
              Confirm Settle
            </MorphButton>
          </div>
        </form>
      </ResponsiveDialogContent>
    </ResponsiveDialog>
  );
}
