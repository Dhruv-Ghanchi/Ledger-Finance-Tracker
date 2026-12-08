import React, { useEffect, useMemo, useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Skeleton } from "@/components/ui/skeleton";
import { formatINR, formatLongDate } from "@/lib/format";
import { Input } from "@/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Button } from "@/components/ui/button";
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
  AlertDialogTrigger,
} from "@/components/ui/alert-dialog";
import ConfirmDialog from "@/components/ConfirmDialog";
import { EmptyState } from "@/components/EmptyState";
import { Pencil, Trash2, Search, ChevronUp, ChevronDown } from "lucide-react";
import { api } from "@/lib/api";
import { toast } from "sonner";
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

export default function DailyEntriesTab({
  entries,
  categories,
  onEdit,
  onAdd,
  onDeleted,
  loading = false,
  error = false,
  lastAddedId = null,
}) {
  const [q, setQ] = useState("");
  const [scope, setScope] = useState("all");
  const [type, setType] = useState("all");
  const [sortDir, setSortDir] = useState("desc"); // 'asc' or 'desc'
  const [swipeDeleteEntry, setSwipeDeleteEntry] = useState(null);
  const isCoarse = usePointerCoarse();
  const shouldReduceMotion = useReducedMotion();

  const filtered = useMemo(() => {
    let result = entries.filter((e) => {
      if (scope !== "all" && e.scope !== scope) return false;
      if (type !== "all" && e.type !== type) return false;
      if (q) {
        const s = q.toLowerCase();
        if (!e.category.toLowerCase().includes(s) && !(e.note || "").toLowerCase().includes(s)) return false;
      }
      return true;
    });

    // Sort by date
    result.sort((a, b) => {
      const dateA = new Date(a.date).getTime();
      const dateB = new Date(b.date).getTime();
      return sortDir === "asc" ? dateA - dateB : dateB - dateA;
    });

    return result;
  }, [entries, q, scope, type, sortDir]);

  const toggleSort = () => {
    setSortDir((prev) => (prev === "asc" ? "desc" : "asc"));
  };

  const del = async (id) => {
    try {
      await api.delete(`/entries/${id}`);
      toast.success("Entry deleted");
      onDeleted?.();
    } catch {
      toast.error("Failed to delete");
    }
  };

  const clearFilters = () => {
    setQ("");
    setScope("all");
    setType("all");
  };

  return (
    <div>
      <div className="flex flex-col sm:flex-row flex-wrap items-start sm:items-center gap-2 mb-4 w-full">
        <div className="relative w-full sm:flex-1 sm:min-w-[220px] sm:max-w-[380px]">
          <Search className="w-4 h-4 absolute left-3 top-1/2 -translate-y-1/2 text-muted-foreground" />
          <Input
            value={q}
            onChange={(e) => setQ(e.target.value)}
            placeholder="Search category or note…"
            className="pl-9 h-9"
            data-testid="entries-search"
          />
        </div>
        <Select value={scope} onValueChange={setScope}>
          <SelectTrigger className="h-9 w-[140px]" data-testid="filter-scope">
            <SelectValue />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value="all">All scopes</SelectItem>
            <SelectItem value="personal">Personal</SelectItem>
            <SelectItem value="business">Business</SelectItem>
          </SelectContent>
        </Select>
        <Select value={type} onValueChange={setType}>
          <SelectTrigger className="h-9 w-[140px]" data-testid="filter-type">
            <SelectValue />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value="all">All types</SelectItem>
            <SelectItem value="income">Income</SelectItem>
            <SelectItem value="expense">Expense</SelectItem>
          </SelectContent>
        </Select>
        <div className="sm:ml-auto w-full sm:w-auto text-xs font-mono tabular text-muted-foreground text-right">
          {filtered.length} of {entries.length}
        </div>
      </div>

      <div className="bg-card border border-border rounded-md overflow-hidden overflow-x-auto scrollbar-none w-full depth-e1">
        <Table className="data-table">
          <TableHeader>
            <TableRow className="hover:bg-transparent">
              <TableHead className="w-[120px] select-none" aria-sort={sortDir === "desc" ? "descending" : "ascending"}>
                <button
                  type="button"
                  onClick={toggleSort}
                  className="flex items-center gap-1 rounded-sm hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
                  aria-label={`Date, sorted ${sortDir === "desc" ? "newest first" : "oldest first"}. Click to reverse.`}
                >
                  Date
                  {sortDir === "desc" ? <ChevronDown className="w-3.5 h-3.5" aria-hidden="true" /> : <ChevronUp className="w-3.5 h-3.5" aria-hidden="true" />}
                </button>
              </TableHead>
              <TableHead>Scope</TableHead>
              <TableHead>Type</TableHead>
              <TableHead>Category</TableHead>
              <TableHead>Note</TableHead>
              <TableHead className="text-right">Amount</TableHead>
              <TableHead className="w-[100px]"></TableHead>
            </TableRow>
          </TableHeader>
          <TableBody data-testid="entries-tbody">
            {loading &&
              Array.from({ length: 5 }).map((_, i) => (
                <TableRow key={`sk-${i}`} data-testid="entry-row-skeleton">
                  <TableCell><Skeleton className="h-4 w-20" /></TableCell>
                  <TableCell><Skeleton className="h-5 w-16 rounded" /></TableCell>
                  <TableCell><Skeleton className="h-4 w-16" /></TableCell>
                  <TableCell>
                    <div className="flex items-center gap-2">
                      <Skeleton className="h-7 w-7 rounded-full shrink-0" />
                      <Skeleton className="h-4 w-24" />
                    </div>
                  </TableCell>
                  <TableCell><Skeleton className="h-4 w-32" /></TableCell>
                  <TableCell className="text-right"><Skeleton className="h-4 w-20 ml-auto" /></TableCell>
                  <TableCell className="text-right"><Skeleton className="h-7 w-14 ml-auto" /></TableCell>
                </TableRow>
              ))}
            {!loading && filtered.length === 0 && (
              <TableRow>
                <TableCell colSpan={7} className="p-6">
                  {error ? (
                    <div className="text-center text-sm text-muted-foreground py-6">
                      Entries couldn't be loaded. Use Retry above.
                    </div>
                  ) : entries.length === 0 ? (
                    <EmptyState
                      variant="entries"
                      title="A clean slate. Log your first expense."
                      prompt="Tap Add entry to record income or expenses."
                      actionLabel={onAdd ? "Add entry" : undefined}
                      onAction={onAdd}
                      className="border-none bg-transparent py-4"
                    />
                  ) : (
                    <EmptyState
                      variant="search"
                      title={q ? `Nothing matches '${q}'.` : "Nothing matches these filters."}
                      prompt="Try a different keyword or reset filters."
                      actionLabel="Clear search"
                      onAction={clearFilters}
                      className="border-none bg-transparent py-4"
                    />
                  )}
                </TableCell>
              </TableRow>
            )}
            <AnimatePresence initial={false}>
              {!loading &&
                filtered.map((e, index) => {
                  const isNewlyAdded = lastAddedId && String(e.id) === String(lastAddedId);
                  const flashClass = isNewlyAdded
                    ? e.scope === "business"
                      ? "flash-business"
                      : "flash-personal"
                    : "";

                  return (
                    <motion.tr
                      key={e.id}
                      initial={shouldReduceMotion ? false : { opacity: 0, y: 6 }}
                      animate={{ opacity: 1, y: 0 }}
                      exit={shouldReduceMotion ? undefined : { opacity: 0, x: -16 }}
                      transition={
                        shouldReduceMotion
                          ? { duration: 0 }
                          : { ...snappy, delay: Math.min(index, 12) * 0.03 }
                      }
                      drag={isCoarse ? "x" : false}
                      dragConstraints={{ left: -120, right: 120 }}
                      dragElastic={0.2}
                      dragSnapToOrigin
                      onDragEnd={(event, info) => {
                        if (!isCoarse) return;
                        const rowWidth = event?.target?.closest?.("tr")?.offsetWidth || 320;
                        if (info.offset.x < -rowWidth * 0.35) {
                          setSwipeDeleteEntry(e);
                        } else if (info.offset.x > rowWidth * 0.35) {
                          onEdit(e);
                        }
                      }}
                      className={`border-b transition-colors hover:bg-muted/40 ${flashClass}`}
                      data-testid={`entry-row-${e.id}`}
                    >
                      <TableCell className="font-mono tabular text-xs whitespace-nowrap">
                        {formatLongDate(e.date)}
                      </TableCell>
                      <TableCell>
                        <span
                          className={`inline-block text-[10px] uppercase tracking-widest font-semibold px-2 py-0.5 rounded ${
                            e.scope === "personal" ? "bg-personal-soft" : "bg-business-soft"
                          }`}
                        >
                          {e.scope}
                        </span>
                      </TableCell>
                      <TableCell className="text-xs uppercase tracking-widest">
                        {e.type === "income" ? (
                          <span className="text-income">▲ Income</span>
                        ) : (
                          <span className="text-destructive">▼ Expense</span>
                        )}
                      </TableCell>
                      <TableCell className="text-sm">{e.category}</TableCell>
                      <TableCell className="text-xs text-muted-foreground max-w-[240px] truncate">
                        {e.note}
                      </TableCell>
                      <TableCell
                        className={`text-right font-mono tabular font-semibold whitespace-nowrap ${
                          e.type === "income" ? "text-income" : "text-foreground"
                        }`}
                      >
                        {e.type === "expense" ? "-" : "+"}
                        {formatINR(e.amount)}
                      </TableCell>
                      <TableCell className="text-right">
                        <div className="flex items-center justify-end gap-1">
                          <Button
                            size="icon"
                            variant="ghost"
                            aria-label={`Edit ${e.category}`}
                            className="h-9 w-9 sm:h-8 sm:w-8"
                            onClick={() => onEdit(e)}
                            data-testid={`edit-${e.id}`}
                          >
                            <Pencil className="w-3.5 h-3.5" />
                          </Button>
                          <AlertDialog>
                            <AlertDialogTrigger asChild>
                              <Button
                                size="icon"
                                variant="ghost"
                                aria-label={`Delete ${e.category}`}
                                className="h-9 w-9 sm:h-8 sm:w-8 text-destructive hover:text-destructive"
                                data-testid={`delete-${e.id}`}
                              >
                                <Trash2 className="w-3.5 h-3.5" />
                              </Button>
                            </AlertDialogTrigger>
                            <AlertDialogContent>
                              <AlertDialogHeader>
                                <AlertDialogTitle>Delete this entry?</AlertDialogTitle>
                                <AlertDialogDescription>
                                  {formatLongDate(e.date)} · {e.category} · {formatINR(e.amount)}
                                </AlertDialogDescription>
                              </AlertDialogHeader>
                              <AlertDialogFooter>
                                <AlertDialogCancel>Cancel</AlertDialogCancel>
                                <AlertDialogAction
                                  onClick={() => del(e.id)}
                                  className="bg-destructive text-destructive-foreground hover:bg-destructive/90"
                                  data-testid={`confirm-delete-${e.id}`}
                                >
                                  Delete
                                </AlertDialogAction>
                              </AlertDialogFooter>
                            </AlertDialogContent>
                          </AlertDialog>
                        </div>
                      </TableCell>
                    </motion.tr>
                  );
                })}
            </AnimatePresence>
          </TableBody>
        </Table>
      </div>

      <ConfirmDialog
        open={!!swipeDeleteEntry}
        onOpenChange={(o) => { if (!o) setSwipeDeleteEntry(null); }}
        title="Delete this entry?"
        description={
          swipeDeleteEntry
            ? `${formatLongDate(swipeDeleteEntry.date)} · ${swipeDeleteEntry.category} · ${formatINR(swipeDeleteEntry.amount)}`
            : undefined
        }
        confirmLabel="Delete"
        destructive
        onConfirm={() => {
          const target = swipeDeleteEntry;
          setSwipeDeleteEntry(null);
          if (target) del(target.id);
        }}
        testId="swipe-delete-entry-dialog"
      />
    </div>
  );
}
