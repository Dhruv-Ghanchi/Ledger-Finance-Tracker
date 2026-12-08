// Indian number formatting (lakhs / crores)
// Backend currently stores amounts as float rupees, so we default isPaise to false
export function formatINR(value, { compact = false, sign = false, isPaise = false } = {}) {
  const num = Number(value ?? 0);
  // Convert paise to rupees if needed
  const rupees = isPaise ? num / 100 : num;
  const abs = Math.abs(rupees);
  const prefix = sign && rupees > 0 ? "+" : rupees < 0 ? "-" : "";

  if (compact) {
    if (abs >= 1_00_00_000) {
      return `${prefix}₹${(abs / 1_00_00_000).toFixed(2)} Cr`;
    }
    if (abs >= 1_00_000) {
      return `${prefix}₹${(abs / 1_00_000).toFixed(2)} L`;
    }
    if (abs >= 1_000) {
      return `${prefix}₹${(abs / 1_000).toFixed(1)}K`;
    }
  }

  const formatted = new Intl.NumberFormat("en-IN", {
    // Paise are shown as two digits (₹1,250.50, not ₹1,250.5); whole rupees stay clean.
    maximumFractionDigits: 2,
    minimumFractionDigits: Number.isInteger(Math.round(abs * 100) / 100) ? 0 : 2,
  }).format(abs);
  return `${prefix}₹${formatted}`;
}

export function formatShortDate(iso) {
  if (!iso) return "";
  const [y, m, d] = iso.split("-");
  return `${d}/${m}/${y.slice(2)}`;
}

export function formatLongDate(iso) {
  if (!iso) return "";
  const dt = new Date(iso + "T00:00:00");
  return dt.toLocaleDateString("en-IN", { day: "2-digit", month: "short", year: "numeric" });
}

export const MONTH_LABELS_SHORT = [
  "Jan", "Feb", "Mar", "Apr", "May", "Jun",
  "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
];
export const MONTH_LABELS_LONG = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
];

const fmtDate = (v) =>
  new Date(v).toLocaleDateString("en-IN", { day: "2-digit", month: "short", year: "numeric" });

// "05 Jun 2027" everywhere: a bare toLocaleDateString() follows the browser locale,
// so 5/6/2027 meant 6 May to some users and 5 June to others. No guessed date while
// the user record is still loading (the old signup+60-day guess was wrong: trial is 180).
export function getSubscriptionExpiry(dbUser) {
  if (dbUser?.plan === "lifetime" || dbUser?.plan === "lifetimefree") return "Lifetime";
  if (dbUser?.subscription_expiry) return fmtDate(dbUser.subscription_expiry);
  if (dbUser?.trial_end) return fmtDate(dbUser.trial_end);
  return "";
}
// Chart axis ticks: one decimal below 10 units so 500 and 1,000 don't both read "1K".
export function formatAxisTick(v) {
  const a = Math.abs(v);
  const unit = a >= 1e7 ? [1e7, "Cr"] : a >= 1e5 ? [1e5, "L"] : a >= 1e3 ? [1e3, "K"] : null;
  if (!unit) return String(v);
  const n = v / unit[0];
  return `${Math.abs(n) < 10 ? Number(n.toFixed(1)) : Math.round(n)}${unit[1]}`;
}
