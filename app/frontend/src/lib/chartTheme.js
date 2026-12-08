// Single source of chart colours: everything reads the CSS theme tokens in index.css.
const v = (name) => `hsl(var(--${name}))`;
export const CHART = {
  income: v("income"),
  expense: v("expense"),
  net: v("foreground"),
  grid: v("border"),
  axis: v("muted-foreground"),
  cursor: v("muted"),
};
export const PIE_COLORS = [1, 2, 3, 4, 5, 6, 7, 8].map((i) => v(`chart-${i}`));
