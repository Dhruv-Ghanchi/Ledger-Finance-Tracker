import { useContext, useEffect, useRef, useState } from "react";
import { MotionConfigContext, useReducedMotion } from "framer-motion";

export const snappy = { type: "spring", stiffness: 500, damping: 30 };
export const gentle = { type: "spring", stiffness: 260, damping: 26 };
export const sheet = { type: "spring", stiffness: 320, damping: 34 };

export const durations = {
  fast: 0.12,
  base: 0.2,
  slow: 0.32,
};

export const fadeUp = {
  initial: { opacity: 0, y: 10 },
  animate: { opacity: 1, y: 0, transition: { duration: durations.base, ease: [0.22, 1, 0.36, 1] } },
  exit: { opacity: 0, y: -6, transition: { duration: durations.fast } },
};

export const scaleIn = {
  initial: { opacity: 0, scale: 0.96 },
  animate: { opacity: 1, scale: 1, transition: snappy },
  exit: { opacity: 0, scale: 0.96, transition: { duration: durations.fast } },
};

export const listContainer = {
  initial: {},
  animate: {
    transition: {
      staggerChildren: 0.03,
    },
  },
};

export const listItem = {
  initial: { opacity: 0, y: 8 },
  animate: { opacity: 1, y: 0, transition: snappy },
  exit: { opacity: 0, height: 0, transition: { duration: 0.18 } },
};

export const pressable = {
  whileTap: { scale: 0.97 },
  whileHover: { y: -1 },
  transition: snappy,
};

/**
 * Counts smoothly from the previous numeric value to [value].
 * Under `prefers-reduced-motion`, returns the target value immediately.
 */
export function useCountUp(value, { duration = 450 } = {}) {
  const target = Number(value ?? 0);
  const safeTarget = Number.isFinite(target) ? target : 0;
  const prefersReduced = useReducedMotion();
  const { reducedMotion: configReduced } = useContext(MotionConfigContext) || {};
  const mediaReduced =
    typeof window !== "undefined" &&
    typeof window.matchMedia === "function" &&
    window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const shouldReduceMotion =
    configReduced === "always" ||
    (configReduced !== "never" && (prefersReduced || mediaReduced));

  const [display, setDisplay] = useState(safeTarget);
  const currentRef = useRef(safeTarget);

  useEffect(() => {
    if (shouldReduceMotion || duration <= 0) {
      currentRef.current = safeTarget;
      setDisplay(safeTarget);
      return;
    }

    const from = currentRef.current;
    if (from === safeTarget) {
      setDisplay(safeTarget);
      return;
    }

    let rafId = null;
    let startTime = null;

    const tick = (now) => {
      if (startTime === null) startTime = now;
      const elapsed = now - startTime;
      const progress = Math.min(1, elapsed / duration);
      // Cubic ease-out
      const eased = 1 - Math.pow(1 - progress, 3);
      const next = from + (safeTarget - from) * eased;
      currentRef.current = next;
      setDisplay(next);

      if (progress < 1) {
        rafId = window.requestAnimationFrame(tick);
      } else {
        currentRef.current = safeTarget;
        setDisplay(safeTarget);
      }
    };

    rafId = window.requestAnimationFrame(tick);
    return () => {
      if (rafId !== null) window.cancelAnimationFrame(rafId);
    };
  }, [safeTarget, duration, shouldReduceMotion]);

  return shouldReduceMotion ? safeTarget : display;
}
