import React, { useState, useEffect, useMemo, useRef, useCallback } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import {
  ResponsiveDialog,
  ResponsiveDialogContent,
  ResponsiveDialogHeader,
  ResponsiveDialogTitle,
  ResponsiveDialogDescription,
  ResponsiveDialogFooter,
} from "@/components/ui/responsive-dialog";
import { Button } from "@/components/ui/button";
import { MorphButton } from "@/components/ui/morph-button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { api } from "@/lib/api";
import { toast } from "sonner";
import { Calendar, Lock, Plus, StickyNote } from "lucide-react";
import { useAuth } from "@/context/AuthContext";
import { hasPremiumAccess } from "@/lib/premium";
import { snappy } from "@/lib/motion";

function sanitizeRawAmount(value) {
  const cleaned = String(value ?? "").replace(/,/g, "").replace(/[^\d.]/g, "");
  const parts = cleaned.split(".");
  if (parts.length === 1) return parts[0];
  return `${parts[0]}.${parts.slice(1).join("").slice(0, 2)}`;
}

function formatIndianInput(raw) {
  if (!raw) return "";
  const hasDot = raw.includes(".");
  const [intPart, decPart = ""] = raw.split(".");
  const formattedInt = intPart
    ? new Intl.NumberFormat("en-IN").format(Number(intPart))
    : "0";
  return hasDot ? `${formattedInt}.${decPart}` : formattedInt;
}

function isoDateDaysAgo(days) {
  const d = new Date();
  d.setDate(d.getDate() - days);
  return d.toISOString().slice(0, 10);
}

export default function AddEntryDialog({
  open,
  onOpenChange,
  categories = [],
  entries = [],
  onSaved,
  editing,
}) {
  const { dbUser } = useAuth();
  const isFreeUser = !hasPremiumAccess(dbUser);
  const shouldReduceMotion = useReducedMotion();

  const today = isoDateDaysAgo(0);
  const yesterday = isoDateDaysAgo(1);

  const [scope, setScope] = useState("personal");
  const [type, setType] = useState("expense");
  const [rawAmount, setRawAmount] = useState("");
  const [category, setCategory] = useState("");
  const [date, setDate] = useState(today);
  const [showDatePicker, setShowDatePicker] = useState(false);
  const [note, setNote] = useState("");
  const [noteExpanded, setNoteExpanded] = useState(false);
  const [showAllCats, setShowAllCats] = useState(false);

  const [status, setStatus] = useState("idle"); // idle | busy | success
  const [errors, setErrors] = useState({});
  const [shakeField, setShakeField] = useState(null);
  const [digitTick, setDigitTick] = useState(0);

  const amountRef = useRef(null);
  const firstCatRef = useRef(null);
  const dateRef = useRef(null);

  useEffect(() => {
    if (editing) {
      setScope(editing.scope);
      setType(editing.type);
      setRawAmount(sanitizeRawAmount(String(editing.amount)));
      setCategory(editing.category);
      setDate(editing.date);
      setShowDatePicker(editing.date !== today && editing.date !== yesterday);
      setNote(editing.note || "");
      setNoteExpanded(Boolean(editing.note));
      setShowAllCats(false);
      setErrors({});
      setStatus("idle");
    } else if (open) {
      setScope("personal");
      setType("expense");
      setRawAmount("");
      setCategory("");
      setDate(today);
      setShowDatePicker(false);
      setNote("");
      setNoteExpanded(false);
      setShowAllCats(false);
      setErrors({});
      setStatus("idle");
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [editing, open]);

  // Most recent categories first from already-loaded entries
  const recentOrder = useMemo(() => {
    const order = new Map();
    const sorted = [...(entries || [])].sort(
      (a, b) => new Date(b.date).getTime() - new Date(a.date).getTime()
    );
    for (const e of sorted) {
      if (e.category && !order.has(e.category)) {
        order.set(e.category, order.size);
      }
    }
    return order;
  }, [entries]);

  const filteredCats = useMemo(() => {
    const base = categories
      .filter((c) => c.type === type)
      .filter((c) => !isFreeUser || c.is_preset);
    return base.sort((a, b) => {
      const ra = recentOrder.has(a.name) ? recentOrder.get(a.name) : 9999;
      const rb = recentOrder.has(b.name) ? recentOrder.get(b.name) : 9999;
      if (ra !== rb) return ra - rb;
      return a.name.localeCompare(b.name);
    });
  }, [categories, type, isFreeUser, recentOrder]);

  const visibleCats = useMemo(() => {
    if (showAllCats || filteredCats.length <= 8) return filteredCats;
    const top = filteredCats.slice(0, 8);
    if (category && !top.some((c) => c.name === category)) {
      const selectedObj = filteredCats.find((c) => c.name === category);
      if (selectedObj) return [selectedObj, ...top.slice(0, 7)];
    }
    return top;
  }, [filteredCats, showAllCats, category]);

  useEffect(() => {
    if (category && !filteredCats.find((c) => c.name === category)) {
      setCategory("");
    }
  }, [type, filteredCats, isFreeUser]); // eslint-disable-line

  const triggerShake = (field) => {
    setShakeField(null);
    window.requestAnimationFrame(() => setShakeField(field));
  };

  const handleAmountChange = (e) => {
    const next = sanitizeRawAmount(e.target.value);
    if (next !== rawAmount) {
      setRawAmount(next);
      setDigitTick((t) => t + 1);
      if (errors.amount) setErrors((prev) => ({ ...prev, amount: undefined }));
    }
  };

  const save = useCallback(
    async ({ keepOpen = false } = {}) => {
      const numAmount = Number(rawAmount);
      const nextErrors = {};
      if (!rawAmount || !Number.isFinite(numAmount) || numAmount <= 0) {
        nextErrors.amount = "Enter an amount above zero";
      }
      if (!category) {
        nextErrors.category = "Choose a category";
      }
      if (!date) {
        nextErrors.date = "Choose a date";
      }

      if (Object.keys(nextErrors).length > 0) {
        setErrors(nextErrors);
        if (nextErrors.amount) {
          triggerShake("amount");
          amountRef.current?.focus();
        } else if (nextErrors.category) {
          triggerShake("category");
          firstCatRef.current?.focus();
        } else if (nextErrors.date) {
          triggerShake("date");
          dateRef.current?.focus();
        }
        return;
      }

      setStatus("busy");
      try {
        const payload = { date, amount: numAmount, type, scope, category, note };
        let res;
        if (editing && editing.id) {
          res = await api.put(`/entries/${editing.id}`, payload);
          toast.success("Entry updated");
        } else {
          res = await api.post("/entries", payload);
          toast.success("Entry added");
        }

        setStatus("success");
        if (!shouldReduceMotion) {
          await new Promise((r) => setTimeout(r, 220));
        }

        if (keepOpen) {
          setRawAmount("");
          setNote("");
          setNoteExpanded(false);
          setErrors({});
          setStatus("idle");
          onSaved?.(res.data, true);
          window.requestAnimationFrame(() => amountRef.current?.focus());
        } else {
          onSaved?.(res.data, false);
        }
      } catch (e) {
        setStatus("idle");
        toast.error(e?.response?.data?.detail || "Failed to save");
      }
    },
    [rawAmount, category, date, type, scope, note, editing, onSaved, shouldReduceMotion]
  );

  const handleKeyDown = (e) => {
    if ((e.metaKey || e.ctrlKey) && e.key === "Enter" && status === "idle") {
      e.preventDefault();
      save({ keepOpen: false });
    }
  };

  const displayAmount = formatIndianInput(rawAmount);
  const scopeAccentBorder =
    scope === "personal" ? "border-t-[3px] border-t-personal" : "border-t-[3px] border-t-business";

  return (
    <ResponsiveDialog open={open} onOpenChange={onOpenChange}>
      <ResponsiveDialogContent
        className={`sm:max-w-[540px] rounded-md ${scopeAccentBorder}`}
        data-testid="add-entry-dialog"
        onKeyDown={handleKeyDown}
      >
        <ResponsiveDialogHeader>
          <ResponsiveDialogTitle className="font-display text-2xl tracking-tight">
            {editing ? "Edit Entry" : "New Entry"}
          </ResponsiveDialogTitle>
          <ResponsiveDialogDescription className="text-xs">
            Type an amount, pick a category, and press ⌘/Ctrl+Enter to save.
          </ResponsiveDialogDescription>
        </ResponsiveDialogHeader>

        {/* Amount First */}
        <div className={shakeField === "amount" ? "animate-shake" : ""}>
          <Label htmlFor="entry-amount-input" className="overline">
            Amount (₹)
          </Label>
          <motion.div
            key={digitTick}
            initial={shouldReduceMotion || digitTick === 0 ? false : { y: 3 }}
            animate={{ y: 0 }}
            transition={{ duration: 0.09, ease: "easeOut" }}
            className={`mt-1.5 flex items-baseline gap-2 rounded-lg border px-4 py-2.5 bg-card transition-colors ${
              errors.amount
                ? "border-destructive"
                : type === "income"
                ? "focus-within:border-income"
                : "focus-within:border-destructive"
            }`}
          >
            <span
              className={`font-mono text-3xl sm:text-[36px] font-bold select-none ${
                type === "income" ? "text-income" : "text-destructive"
              }`}
              aria-hidden="true"
            >
              ₹
            </span>
            <input
              id="entry-amount-input"
              ref={amountRef}
              autoFocus={!editing}
              type="text"
              inputMode="decimal"
              value={displayAmount}
              onChange={handleAmountChange}
              onKeyDown={(e) => {
                if (e.key === "Enter" && !e.metaKey && !e.ctrlKey) {
                  e.preventDefault();
                  firstCatRef.current?.focus();
                }
              }}
              placeholder="0"
              aria-invalid={Boolean(errors.amount)}
              className={`w-full bg-transparent font-mono tabular text-3xl sm:text-[40px] leading-tight font-bold outline-none placeholder:text-muted-foreground/40 ${
                type === "income" ? "text-income" : "text-foreground"
              }`}
              data-testid="entry-amount"
            />
          </motion.div>
          {errors.amount && (
            <p className="text-xs text-destructive mt-1" role="alert">
              {errors.amount}
            </p>
          )}
        </div>

        {/* Scope & Type sliding segmented toggles */}
        <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
          <div className="grid grid-cols-2 gap-1 p-1 rounded-md bg-muted border border-border">
            {[
              { id: "personal", label: "Personal", testId: "scope-personal" },
              { id: "business", label: "Business", testId: "scope-business" },
            ].map((s) => {
              const active = scope === s.id;
              return (
                <button
                  key={s.id}
                  type="button"
                  onClick={() => setScope(s.id)}
                  data-testid={s.testId}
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
                      layoutId="entry-scope-pill"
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

          <div className="grid grid-cols-2 gap-1 p-1 rounded-md bg-muted border border-border">
            {[
              { id: "expense", label: "Expense", testId: "type-expense" },
              { id: "income", label: "Income", testId: "type-income" },
            ].map((t) => {
              const active = type === t.id;
              return (
                <button
                  key={t.id}
                  type="button"
                  onClick={() => setType(t.id)}
                  data-testid={t.testId}
                  className={`relative h-9 rounded-sm text-xs font-semibold transition-colors ${
                    active ? "text-primary-foreground" : "text-muted-foreground hover:text-foreground"
                  }`}
                >
                  {active && (
                    <motion.span
                      layoutId="entry-type-pill"
                      transition={shouldReduceMotion ? { duration: 0 } : snappy}
                      className={`absolute inset-0 rounded-sm ${
                        t.id === "expense" ? "bg-destructive" : "bg-income"
                      }`}
                    />
                  )}
                  <span className="relative z-10">{t.label}</span>
                </button>
              );
            })}
          </div>
        </div>

        {/* Category Pills */}
        <div className={shakeField === "category" ? "animate-shake" : ""}>
          <div className="flex items-center justify-between">
            <Label className="overline">Category</Label>
            {isFreeUser && (
              <span className="text-[11px] text-muted-foreground flex items-center gap-1">
                <Lock className="w-3 h-3" /> Preset only
              </span>
            )}
          </div>
          <div
            className="mt-2 flex flex-wrap gap-2"
            role="radiogroup"
            aria-label="Category"
            data-testid="entry-category"
          >
            {visibleCats.map((c, idx) => {
              const selected = category === c.name;
              const pillColor =
                scope === "personal"
                  ? "bg-personal text-primary-foreground border-personal"
                  : "bg-business text-primary-foreground border-business";
              return (
                <motion.button
                  key={c.id || c.name}
                  ref={idx === 0 ? firstCatRef : undefined}
                  type="button"
                  role="radio"
                  aria-checked={selected}
                  data-testid={`cat-opt-${c.id}`}
                  onClick={() => {
                    setCategory(c.name);
                    if (errors.category) {
                      setErrors((prev) => ({ ...prev, category: undefined }));
                    }
                  }}
                  initial={shouldReduceMotion ? false : { opacity: 0, y: 6 }}
                  animate={{
                    opacity: 1,
                    y: 0,
                    scale: selected && !shouldReduceMotion ? [1, 1.08, 1] : 1,
                  }}
                  transition={
                    shouldReduceMotion
                      ? { duration: 0 }
                      : { ...snappy, delay: Math.min(idx, 10) * 0.02 }
                  }
                  className={`px-3 py-1.5 min-h-[36px] rounded-full border text-xs font-medium transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring ${
                    selected
                      ? pillColor
                      : "bg-card border-border text-foreground hover:border-foreground/40"
                  }`}
                >
                  {c.name}
                </motion.button>
              );
            })}
            {filteredCats.length > 8 && (
              <button
                type="button"
                onClick={() => setShowAllCats((v) => !v)}
                className="px-3 py-1.5 min-h-[36px] rounded-full border border-dashed border-border text-xs font-medium text-muted-foreground hover:text-foreground hover:border-foreground/40 transition-colors"
              >
                {showAllCats ? "Show less" : `+ More (${filteredCats.length - 8})`}
              </button>
            )}
          </div>
          {errors.category && (
            <p className="text-xs text-destructive mt-1" role="alert">
              {errors.category}
            </p>
          )}
        </div>

        {/* Date quick chips */}
        <div className={shakeField === "date" ? "animate-shake" : ""}>
          <Label className="overline">Date</Label>
          <div className="mt-1.5 flex flex-wrap items-center gap-2">
            {[
              { label: "Today", value: today },
              { label: "Yesterday", value: yesterday },
            ].map((chip) => {
              const active = !showDatePicker && date === chip.value;
              return (
                <button
                  key={chip.label}
                  type="button"
                  onClick={() => {
                    setDate(chip.value);
                    setShowDatePicker(false);
                    if (errors.date) setErrors((prev) => ({ ...prev, date: undefined }));
                  }}
                  className={`px-3 py-1.5 min-h-[36px] rounded-full border text-xs font-medium transition-colors ${
                    active
                      ? "bg-foreground text-background border-foreground"
                      : "bg-card border-border text-muted-foreground hover:text-foreground"
                  }`}
                >
                  {chip.label}
                </button>
              );
            })}
            <button
              type="button"
              onClick={() => setShowDatePicker((v) => !v)}
              className={`px-3 py-1.5 min-h-[36px] rounded-full border text-xs font-medium inline-flex items-center gap-1.5 transition-colors ${
                showDatePicker || (date !== today && date !== yesterday)
                  ? "bg-foreground text-background border-foreground"
                  : "bg-card border-border text-muted-foreground hover:text-foreground"
              }`}
            >
              <Calendar className="w-3.5 h-3.5" />
              {date !== today && date !== yesterday ? date : "Pick…"}
            </button>
            <Input
              ref={dateRef}
              type="date"
              value={date}
              onChange={(e) => {
                setDate(e.target.value);
                setShowDatePicker(true);
                if (errors.date) setErrors((prev) => ({ ...prev, date: undefined }));
              }}
              aria-label="Entry date"
              className={`font-mono h-9 w-[155px] ${showDatePicker ? "" : "sr-only"}`}
              data-testid="entry-date"
            />
          </div>
          {errors.date && (
            <p className="text-xs text-destructive mt-1" role="alert">
              {errors.date}
            </p>
          )}
        </div>

        {/* Note collapsed behind "Add note" */}
        <div>
          {!noteExpanded ? (
            <button
              type="button"
              onClick={() => setNoteExpanded(true)}
              aria-expanded="false"
              data-testid="entry-note-toggle"
              className="inline-flex items-center gap-1.5 text-xs font-medium text-muted-foreground hover:text-foreground transition-colors py-1"
            >
              <Plus className="w-3.5 h-3.5" />
              <StickyNote className="w-3.5 h-3.5" />
              Add note
            </button>
          ) : (
            <AnimatePresence initial={false}>
              <motion.div
                initial={shouldReduceMotion ? false : { opacity: 0, height: 0 }}
                animate={{ opacity: 1, height: "auto" }}
                exit={shouldReduceMotion ? undefined : { opacity: 0, height: 0 }}
              >
                <Label className="overline">Note (optional)</Label>
                <Textarea
                  value={note}
                  onChange={(e) => setNote(e.target.value)}
                  className="mt-1 min-h-[68px]"
                  placeholder="Add a note…"
                  data-testid="entry-note"
                />
              </motion.div>
            </AnimatePresence>
          )}
        </div>

        <ResponsiveDialogFooter className="gap-2">
          <Button
            type="button"
            variant="outline"
            onClick={() => onOpenChange(false)}
            data-testid="entry-cancel"
          >
            Cancel
          </Button>
          {!editing && (
            <Button
              type="button"
              variant="secondary"
              disabled={status !== "idle"}
              onClick={() => save({ keepOpen: true })}
            >
              Save & add another
            </Button>
          )}
          <MorphButton
            type="button"
            status={status}
            busyLabel="Saving…"
            successLabel="Saved"
            onClick={() => save({ keepOpen: false })}
            className="bg-foreground text-background hover:bg-foreground/90"
            data-testid="entry-save"
          >
            {editing ? "Save changes" : "Add entry"}
          </MorphButton>
        </ResponsiveDialogFooter>
      </ResponsiveDialogContent>
    </ResponsiveDialog>
  );
}
