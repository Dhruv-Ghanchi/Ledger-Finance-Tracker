import React, { useState, useEffect, useRef } from "react";
import { motion, useReducedMotion } from "framer-motion";
import {
  ResponsiveDialog,
  ResponsiveDialogContent,
  ResponsiveDialogHeader,
  ResponsiveDialogTitle,
} from "@/components/ui/responsive-dialog";
import { Input } from "@/components/ui/input";
import { Button } from "@/components/ui/button";
import { MorphButton } from "@/components/ui/morph-button";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { snappy } from "@/lib/motion";

export default function AddDebtDialog({ open, onOpenChange, onSave, editingDebt = null }) {
  const shouldReduceMotion = useReducedMotion();
  const [personName, setPersonName] = useState("");
  const [amount, setAmount] = useState("");
  const [type, setType] = useState("to_pay");
  const [expectedDate, setExpectedDate] = useState("");
  const [note, setNote] = useState("");
  const [errors, setErrors] = useState({});
  const [shakeField, setShakeField] = useState(null);
  const [busy, setBusy] = useState(false);

  const personRef = useRef(null);
  const amountRef = useRef(null);

  useEffect(() => {
    if (open) {
      setErrors({});
      setShakeField(null);
      setBusy(false);
      if (editingDebt) {
        setPersonName(editingDebt.person_name || "");
        setAmount(editingDebt.amount?.toString() || "");
        setType(editingDebt.type || "to_pay");
        setExpectedDate(editingDebt.expected_date || "");
        setNote(editingDebt.note || "");
      } else {
        setPersonName("");
        setAmount("");
        setType("to_pay");
        setExpectedDate(new Date().toISOString().split("T")[0]);
        setNote("");
      }
    }
  }, [open, editingDebt]);

  const handleSubmit = async (e) => {
    e.preventDefault();
    const nextErrors = {};
    if (!personName.trim()) nextErrors.personName = "Enter a person or entity";
    if (!amount || parseFloat(amount) <= 0) nextErrors.amount = "Enter a valid amount";
    if (!expectedDate) nextErrors.expectedDate = "Choose an expected date";

    if (Object.keys(nextErrors).length > 0) {
      setErrors(nextErrors);
      if (nextErrors.personName) {
        setShakeField("person");
        personRef.current?.focus();
      } else if (nextErrors.amount) {
        setShakeField("amount");
        amountRef.current?.focus();
      }
      return;
    }

    setBusy(true);
    try {
      await onSave({
        ...(editingDebt ? { id: editingDebt.id } : {}),
        person_name: personName.trim(),
        amount: parseFloat(amount),
        type,
        expected_date: expectedDate,
        note,
      });
    } finally {
      setBusy(false);
    }
  };

  return (
    <ResponsiveDialog open={open} onOpenChange={onOpenChange}>
      <ResponsiveDialogContent className="sm:max-w-[440px]">
        <ResponsiveDialogHeader>
          <ResponsiveDialogTitle className="font-display text-2xl">
            {editingDebt ? "Edit IOU" : "Add IOU"}
          </ResponsiveDialogTitle>
        </ResponsiveDialogHeader>
        <form onSubmit={handleSubmit} className="space-y-4 mt-2" noValidate>
          {/* Sliding Type Toggle */}
          <div className="grid grid-cols-2 gap-1 p-1 rounded-md bg-muted border border-border">
            {[
              { id: "to_collect", label: "I Need To Collect" },
              { id: "to_pay", label: "I Need To Pay" },
            ].map((t) => {
              const active = type === t.id;
              return (
                <button
                  key={t.id}
                  type="button"
                  onClick={() => setType(t.id)}
                  className={`relative h-9 rounded-sm text-xs font-semibold transition-colors ${
                    active
                      ? "text-primary-foreground"
                      : t.id === "to_collect"
                      ? "text-personal"
                      : "text-[#B45309]"
                  }`}
                >
                  {active && (
                    <motion.span
                      layoutId="debt-type-pill"
                      transition={shouldReduceMotion ? { duration: 0 } : snappy}
                      className={`absolute inset-0 rounded-sm ${
                        t.id === "to_collect" ? "bg-personal" : "bg-business"
                      }`}
                    />
                  )}
                  <span className="relative z-10">{t.label}</span>
                </button>
              );
            })}
          </div>

          <div className={`space-y-1.5 ${shakeField === "person" ? "animate-shake" : ""}`}>
            <Label>Who?</Label>
            <Input
              ref={personRef}
              placeholder="Person or Company Name"
              value={personName}
              onChange={(e) => {
                setPersonName(e.target.value);
                if (errors.personName) setErrors((p) => ({ ...p, personName: undefined }));
              }}
              aria-invalid={Boolean(errors.personName)}
            />
            {errors.personName && <p className="text-xs text-destructive">{errors.personName}</p>}
          </div>

          <div className="grid grid-cols-2 gap-4">
            <div className={`space-y-1.5 ${shakeField === "amount" ? "animate-shake" : ""}`}>
              <Label>Amount (₹)</Label>
              <Input
                ref={amountRef}
                type="number"
                step="0.01"
                min="0"
                placeholder="0.00"
                className="font-mono tabular"
                value={amount}
                onChange={(e) => {
                  setAmount(e.target.value);
                  if (errors.amount) setErrors((p) => ({ ...p, amount: undefined }));
                }}
                aria-invalid={Boolean(errors.amount)}
              />
              {errors.amount && <p className="text-xs text-destructive">{errors.amount}</p>}
            </div>

            <div className="space-y-1.5">
              <Label>Expected Date</Label>
              <Input
                type="date"
                className="font-mono"
                value={expectedDate}
                onChange={(e) => setExpectedDate(e.target.value)}
              />
            </div>
          </div>

          <div className="space-y-1.5">
            <Label>Note (Optional)</Label>
            <Textarea
              placeholder="Reason or additional details..."
              value={note}
              onChange={(e) => setNote(e.target.value)}
              rows={2}
            />
          </div>

          <div className="flex justify-end gap-3 pt-2">
            <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>
              Cancel
            </Button>
            <MorphButton type="submit" status={busy ? "busy" : "idle"} busyLabel="Saving…">
              {editingDebt ? "Save Changes" : "Add IOU"}
            </MorphButton>
          </div>
        </form>
      </ResponsiveDialogContent>
    </ResponsiveDialog>
  );
}
