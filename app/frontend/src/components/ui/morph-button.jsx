import * as React from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Check, Loader2 } from "lucide-react";
import { Button } from "@/components/ui/button";
import { durations } from "@/lib/motion";

/**
 * Submit button that crossfades smoothly between idle label, spinner, and checkmark.
 */
export function MorphButton({
  status = "idle", // "idle" | "busy" | "success"
  children,
  busyLabel,
  successLabel = "Saved",
  disabled,
  ...props
}) {
  const shouldReduceMotion = useReducedMotion();
  const isBusy = status === "busy";
  const isSuccess = status === "success";
  const transition = shouldReduceMotion ? { duration: 0 } : { duration: durations.fast };

  return (
    <Button disabled={disabled || isBusy} {...props}>
      <AnimatePresence mode="wait" initial={false}>
        {isBusy ? (
          <motion.span
            key="busy"
            initial={shouldReduceMotion ? false : { opacity: 0, scale: 0.9 }}
            animate={{ opacity: 1, scale: 1 }}
            exit={shouldReduceMotion ? undefined : { opacity: 0, scale: 0.9 }}
            transition={transition}
            className="inline-flex items-center gap-2"
          >
            <Loader2 className="w-4 h-4 animate-spin motion-reduce:animate-none" aria-hidden="true" />
            {busyLabel ? <span>{busyLabel}</span> : <span className="sr-only">Saving…</span>}
          </motion.span>
        ) : isSuccess ? (
          <motion.span
            key="success"
            initial={shouldReduceMotion ? false : { opacity: 0, scale: 0.85 }}
            animate={{ opacity: 1, scale: 1 }}
            exit={shouldReduceMotion ? undefined : { opacity: 0, scale: 0.9 }}
            transition={transition}
            className="inline-flex items-center gap-1.5"
          >
            <Check className="w-4 h-4" aria-hidden="true" />
            <span>{successLabel}</span>
          </motion.span>
        ) : (
          <motion.span
            key="idle"
            initial={shouldReduceMotion ? false : { opacity: 0, y: 2 }}
            animate={{ opacity: 1, y: 0 }}
            exit={shouldReduceMotion ? undefined : { opacity: 0, y: -2 }}
            transition={transition}
            className="inline-flex items-center gap-2"
          >
            {children}
          </motion.span>
        )}
      </AnimatePresence>
    </Button>
  );
}
