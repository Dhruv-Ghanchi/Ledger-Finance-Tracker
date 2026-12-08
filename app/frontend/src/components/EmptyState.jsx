import React from "react";
import { Button } from "@/components/ui/button";
import { cn } from "@/lib/utils";

/**
 * Monochrome line-art empty state with a single accent stroke in the active scope hue.
 * Idles with a gentle 4s float (disabled automatically under prefers-reduced-motion).
 */
export function EmptyState({
  variant = "entries", // "entries" | "ious" | "analytics" | "search"
  scope = "personal",  // "personal" | "business"
  title,
  prompt,
  actionLabel,
  onAction,
  className,
}) {
  const accentStroke =
    scope === "business" ? "hsl(var(--business))" : "hsl(var(--personal))";

  return (
    <div
      className={cn(
        "flex flex-col items-center justify-center text-center py-10 px-6 rounded-xl border border-dashed border-border bg-card/50",
        className
      )}
    >
      <div className="empty-float mb-4" aria-hidden="true">
        <EmptyIllustration variant={variant} accentStroke={accentStroke} />
      </div>
      <div className="text-sm font-medium text-foreground">{title}</div>
      {prompt && (
        <p className="text-xs text-muted-foreground mt-1 max-w-xs">{prompt}</p>
      )}
      {actionLabel && onAction && (
        <Button
          type="button"
          variant="outline"
          size="sm"
          onClick={onAction}
          className="mt-4"
        >
          {actionLabel}
        </Button>
      )}
    </div>
  );
}

function EmptyIllustration({ variant, accentStroke }) {
  const baseStroke = "hsl(var(--foreground) / 0.22)";

  if (variant === "ious") {
    return (
      <svg width="72" height="56" viewBox="0 0 72 56" fill="none">
        <rect x="8" y="14" width="24" height="30" rx="4" stroke={baseStroke} strokeWidth="2" />
        <rect x="40" y="12" width="24" height="30" rx="4" stroke={baseStroke} strokeWidth="2" />
        <path d="M28 24H44" stroke={accentStroke} strokeWidth="2.2" strokeLinecap="round" />
        <path d="M39 19L44 24L39 29" stroke={accentStroke} strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" />
        <line x1="14" y1="22" x2="24" y2="22" stroke={baseStroke} strokeWidth="2" strokeLinecap="round" />
        <line x1="46" y1="32" x2="58" y2="32" stroke={baseStroke} strokeWidth="2" strokeLinecap="round" />
      </svg>
    );
  }

  if (variant === "analytics") {
    return (
      <svg width="72" height="56" viewBox="0 0 72 56" fill="none">
        <line x1="10" y1="46" x2="62" y2="46" stroke={baseStroke} strokeWidth="2" strokeLinecap="round" />
        <rect x="16" y="30" width="8" height="16" rx="2" stroke={baseStroke} strokeWidth="2" />
        <rect x="32" y="20" width="8" height="26" rx="2" stroke={accentStroke} strokeWidth="2" />
        <rect x="48" y="26" width="8" height="20" rx="2" stroke={baseStroke} strokeWidth="2" />
        <path d="M16 20L36 10L56 16" stroke={baseStroke} strokeWidth="1.8" strokeLinecap="round" strokeDasharray="3 3" />
      </svg>
    );
  }

  if (variant === "search") {
    return (
      <svg width="72" height="56" viewBox="0 0 72 56" fill="none">
        <circle cx="32" cy="25" r="14" stroke={baseStroke} strokeWidth="2" />
        <line x1="42" y1="35" x2="54" y2="47" stroke={accentStroke} strokeWidth="2.4" strokeLinecap="round" />
        <line x1="27" y1="25" x2="37" y2="25" stroke={baseStroke} strokeWidth="2" strokeLinecap="round" />
      </svg>
    );
  }

  // entries (clean slate / receipt)
  return (
    <svg width="72" height="56" viewBox="0 0 72 56" fill="none">
      <rect x="18" y="8" width="36" height="40" rx="5" stroke={baseStroke} strokeWidth="2" />
      <line x1="26" y1="20" x2="46" y2="20" stroke={accentStroke} strokeWidth="2.2" strokeLinecap="round" />
      <line x1="26" y1="29" x2="42" y2="29" stroke={baseStroke} strokeWidth="2" strokeLinecap="round" />
      <line x1="26" y1="37" x2="38" y2="37" stroke={baseStroke} strokeWidth="2" strokeLinecap="round" />
    </svg>
  );
}
