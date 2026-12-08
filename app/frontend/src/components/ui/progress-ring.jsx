import React from "react";
import { motion, useReducedMotion } from "framer-motion";
import { gentle } from "@/lib/motion";
import { cn } from "@/lib/utils";

/**
 * Animated SVG progress ring using framer-motion `pathLength`.
 * Transitions smoothly from the previous value and settles immediately
 * when `prefers-reduced-motion` is enabled.
 */
export function ProgressRing({
  progress = 0,
  size = 40,
  strokeWidth = 4,
  color = "hsl(var(--personal))",
  trackColor = "hsl(var(--muted))",
  label,
  className,
}) {
  const shouldReduceMotion = useReducedMotion();
  const clamped = Math.max(0, Math.min(1, Number(progress) || 0));
  const r = (size - strokeWidth) / 2;
  const cx = size / 2;
  const cy = size / 2;

  return (
    <div
      className={cn("relative inline-flex items-center justify-center shrink-0", className)}
      style={{ width: size, height: size }}
    >
      <svg
        width={size}
        height={size}
        viewBox={`0 0 ${size} ${size}`}
        className="-rotate-90"
        aria-hidden="true"
      >
        <circle
          cx={cx}
          cy={cy}
          r={r}
          fill="none"
          stroke={trackColor}
          strokeWidth={strokeWidth}
        />
        <motion.circle
          cx={cx}
          cy={cy}
          r={r}
          fill="none"
          stroke={color}
          strokeWidth={strokeWidth}
          strokeLinecap="round"
          initial={false}
          animate={{ pathLength: clamped }}
          transition={shouldReduceMotion ? { duration: 0 } : gentle}
        />
      </svg>
      {label !== undefined && (
        <span className="absolute inset-0 flex items-center justify-center font-mono text-[10px] font-semibold">
          {label}
        </span>
      )}
    </div>
  );
}
