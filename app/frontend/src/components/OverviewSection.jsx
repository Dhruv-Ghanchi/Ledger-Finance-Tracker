import { CHART, CHART_IDS, PIE_COLORS } from "@/lib/chartTheme";
import React, { useMemo, useState, useEffect } from "react";
import { motion, useReducedMotion } from "framer-motion";
import { formatAxisTick, formatINR, MONTH_LABELS_LONG } from "@/lib/format";
import { fyLabel, fyMonths } from "@/lib/fy";
import { ArrowUpRight, ArrowDownRight, TrendingUp } from "lucide-react";
import {
  BarChart, Bar, XAxis, YAxis, CartesianGrid, Tooltip, Legend, ResponsiveContainer,
  PieChart, Pie, Cell, Sector, AreaChart, Area,
} from "recharts";
import { Skeleton } from "@/components/ui/skeleton";
import { ProgressRing } from "@/components/ui/progress-ring";
import { EmptyState } from "@/components/EmptyState";
import { useCountUp, snappy } from "@/lib/motion";

function RollingINR({ value, compact = false, sign = false, className = "" }) {
  const animated = useCountUp(value ?? 0);
  const formatted = formatINR(animated, { compact, sign });
  return (
    <span className={`tabular ${className}`} title={formatINR(value, { compact, sign })}>
      {formatted}
    </span>
  );
}

function Kpi({ label, rawValue, compact = false, sign = false, sub, tone = "default", testId }) {
  const toneClass =
    tone === "personal"
      ? "text-personal"
      : tone === "business"
      ? "text-[#B45309]"
      : "text-foreground";
  return (
    <div
      className="bg-card border border-border p-6 rounded-md depth-e1 hover-lift"
      data-testid={testId}
    >
      <div className="overline">{label}</div>
      {/* nowrap keeps the sign with the amount; six cards share a row at lg, so step the size down there */}
      <div
        className={`font-mono tabular text-2xl sm:text-3xl lg:text-2xl 2xl:text-3xl font-semibold tracking-tight mt-3 whitespace-nowrap overflow-hidden text-ellipsis ${toneClass}`}
      >
        <RollingINR value={rawValue} compact={compact} sign={sign} />
      </div>
      {sub && <div className="text-xs text-muted-foreground mt-2 font-mono">{sub}</div>}
    </div>
  );
}

function GlassChartTooltip({ active, payload, label, sign = false }) {
  if (!active || !payload || !payload.length) return null;
  return (
    <div className="glass-surface border border-border rounded-md px-3 py-2 text-xs font-mono">
      {label && <div className="font-semibold text-foreground mb-1">{label}</div>}
      <div className="space-y-0.5">
        {payload.map((entry, idx) => (
          <div key={idx} className="flex items-center justify-between gap-4">
            <span className="flex items-center gap-1.5 text-muted-foreground">
              <span
                className="w-2 h-2 rounded-sm shrink-0"
                style={{ backgroundColor: entry.color || CHART.net }}
              />
              {entry.name}
            </span>
            <span className="font-semibold text-foreground tabular">
              {formatINR(entry.value, { sign })}
            </span>
          </div>
        ))}
      </div>
    </div>
  );
}

function ActivePieSlice(props) {
  const {
    cx, cy, innerRadius, outerRadius, startAngle, endAngle, fill,
  } = props;
  return (
    <Sector
      cx={cx}
      cy={cy}
      innerRadius={innerRadius}
      outerRadius={outerRadius + 6}
      startAngle={startAngle}
      endAngle={endAngle}
      fill={fill}
      stroke="#fff"
      strokeWidth={2}
    />
  );
}

function OverviewSkeleton() {
  return (
    <section data-testid="overview-skeleton" aria-busy="true" aria-label="Loading overview">
      <div className="mb-6 space-y-2">
        <Skeleton className="h-3 w-20" />
        <Skeleton className="h-9 w-56" />
      </div>
      <Skeleton className="h-[136px] w-full rounded-lg mb-4" />
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-6 gap-4">
        {Array.from({ length: 6 }).map((_, i) => (
          <div key={i} className="bg-card border border-border p-6 rounded-md space-y-3">
            <Skeleton className="h-3 w-24" />
            <Skeleton className="h-8 w-32" />
            <Skeleton className="h-3 w-28" />
          </div>
        ))}
      </div>
      <div className="grid grid-cols-1 lg:grid-cols-3 gap-4 mt-6">
        <Skeleton className="lg:col-span-2 h-[352px] rounded-md" />
        <Skeleton className="h-[352px] rounded-md" />
      </div>
    </section>
  );
}

export default function OverviewSection({
  monthly,
  yearly,
  year,
  month,
  fyStart,
  debts = [],
  loading = false,
  onAddEntry,
}) {
  const shouldReduceMotion = useReducedMotion();
  const [heroScope, setHeroScope] = useState("personal");
  const [hoveredBarIdx, setHoveredBarIdx] = useState(null);
  const [activePieIdx, setActivePieIdx] = useState(null);
  const [hiddenCats, setHiddenCats] = useState(() => new Set());
  const [scrubPoint, setScrubPoint] = useState(null);

  const totals = monthly?.totals || { income: 0, expense: 0, net: 0 };
  const personal = monthly?.personal || { income: 0, expense: 0, net: 0 };
  const business = monthly?.business || { income: 0, expense: 0, net: 0 };

  const barData = useMemo(
    () =>
      (yearly?.rows || []).map((r) => ({
        label: `${MONTH_LABELS_LONG[r.month - 1].slice(0, 3)}`,
        income: r.total_income,
        expense: r.total_expense,
      })),
    [yearly]
  );

  const pieData = useMemo(() => {
    const catMap = {};
    const pushCat = (obj) => {
      Object.entries(obj || {}).forEach(([k, v]) => {
        if (v.expense > 0) catMap[k] = (catMap[k] || 0) + v.expense;
      });
    };
    pushCat(monthly?.personal?.by_category);
    pushCat(monthly?.business?.by_category);
    return Object.entries(catMap)
      .map(([name, value]) => ({ name, value }))
      .sort((a, b) => b.value - a.value)
      .slice(0, 8);
  }, [monthly]);

  const visiblePieData = useMemo(
    () => pieData.filter((d) => !hiddenCats.has(d.name)),
    [pieData, hiddenCats]
  );

  const totalCategoryExpense = useMemo(
    () => visiblePieData.reduce((acc, d) => acc + d.value, 0),
    [visiblePieData]
  );

  const lineData = useMemo(
    () =>
      (yearly?.rows || []).map((r) => ({
        label: MONTH_LABELS_LONG[r.month - 1].slice(0, 3),
        net: r.total_net,
      })),
    [yearly]
  );

  useEffect(() => {
    setScrubPoint(null);
    setActivePieIdx(null);
  }, [fyStart, month, year]);

  const defaultScrub = useMemo(() => {
    if (!lineData.length) return { label: MONTH_LABELS_LONG[month - 1].slice(0, 3), net: 0 };
    const selectedLabel = MONTH_LABELS_LONG[month - 1].slice(0, 3);
    return lineData.find((d) => d.label === selectedLabel) || lineData[lineData.length - 1];
  }, [lineData, month]);

  const activeScrub = scrubPoint || defaultScrub;
  const activeSlice =
    activePieIdx !== null && visiblePieData[activePieIdx]
      ? visiblePieData[activePieIdx]
      : null;

  const pieCenterAmount = useCountUp(
    activeSlice ? activeSlice.value : totalCategoryExpense
  );
  const pieCenterShare = activeSlice && totalCategoryExpense > 0
    ? Math.round((activeSlice.value / totalCategoryExpense) * 100)
    : 100;

  // Indian FY elapsed progress (Apr..Mar)
  const fyProgress = useMemo(() => {
    const months = fyMonths(fyStart);
    const idx = months.findIndex((m) => m.year === year && m.month === month);
    if (idx >= 0) return (idx + 1) / 12;
    const now = new Date();
    const curIdx = months.findIndex(
      (m) => m.year === now.getFullYear() && m.month === now.getMonth() + 1
    );
    return curIdx >= 0 ? (curIdx + 1) / 12 : 1;
  }, [fyStart, year, month]);

  if (loading) return <OverviewSkeleton />;

  const yearlyTotals = yearly?.totals || {
    total_income: 0,
    total_expense: 0,
    total_net: 0,
    personal_net: 0,
    business_net: 0,
  };

  const pendingDebts = debts.filter((d) => d.status === "pending");
  const totalToPay = pendingDebts
    .filter((d) => d.type === "to_pay")
    .reduce((sum, d) => sum + d.amount, 0);
  const totalToCollect = pendingDebts
    .filter((d) => d.type === "to_collect")
    .reduce((sum, d) => sum + d.amount, 0);

  const heroData = heroScope === "personal" ? personal : business;
  const heroTone = heroScope === "personal" ? "personal" : "business";

  const toggleCategory = (name) => {
    setHiddenCats((prev) => {
      const next = new Set(prev);
      if (next.has(name)) next.delete(name);
      else if (next.size < pieData.length - 1) next.add(name);
      return next;
    });
    setActivePieIdx(null);
  };

  return (
    <section data-testid="overview-section">
      <div className="flex items-end justify-between mb-6 gap-4 flex-wrap">
        <div>
          <div className="overline">Overview</div>
          <h2 className="font-display text-3xl sm:text-4xl font-semibold tracking-tight mt-1">
            {MONTH_LABELS_LONG[month - 1]} {year}
          </h2>
        </div>

        {/* Sliding Personal / Business scope toggle + FY progress ring */}
        <div className="flex items-center gap-4 ml-auto">
          <div
            className="inline-flex items-center rounded-full bg-muted p-1 border border-border"
            role="group"
            aria-label="Hero balance scope"
          >
            {[
              { id: "personal", label: "Personal" },
              { id: "business", label: "Business" },
            ].map((item) => {
              const active = heroScope === item.id;
              return (
                <button
                  key={item.id}
                  type="button"
                  onClick={() => setHeroScope(item.id)}
                  className={`relative px-3.5 py-1.5 rounded-full text-xs font-semibold transition-colors ${
                    active
                      ? "text-primary-foreground"
                      : item.id === "personal"
                      ? "text-personal hover:text-foreground"
                      : "text-[#B45309] hover:text-foreground"
                  }`}
                >
                  {active && (
                    <motion.span
                      layoutId="overview-scope-pill"
                      transition={shouldReduceMotion ? { duration: 0 } : snappy}
                      className={`absolute inset-0 rounded-full transition-colors duration-200 ${
                        item.id === "personal" ? "bg-personal" : "bg-business"
                      }`}
                    />
                  )}
                  <span className="relative z-10">{item.label}</span>
                </button>
              );
            })}
          </div>

          <div className="hidden sm:flex items-center gap-3 text-xs text-muted-foreground font-mono">
            <ProgressRing
              progress={fyProgress}
              size={38}
              strokeWidth={3.5}
              color={heroScope === "personal" ? CHART.personal : CHART.business}
              label={`${Math.round(fyProgress * 12)}/12`}
            />
            <div className="text-right">
              <div>{fyLabel(fyStart)} · 12 months</div>
              <div className="text-[11px] text-muted-foreground/80 mt-0.5">
                FY Expense: <RollingINR value={yearlyTotals.total_expense} />
              </div>
            </div>
          </div>
        </div>
      </div>

      {/* Hero balance card (e2 + single subtle radial glow in active scope hue) */}
      <div
        className={`relative overflow-hidden bg-card border border-border rounded-lg p-6 mb-5 transition-shadow duration-300 ${
          heroScope === "personal" ? "glow-personal" : "glow-business"
        }`}
      >
        <div
          aria-hidden="true"
          className="pointer-events-none absolute -top-24 -left-16 h-64 w-64 rounded-full blur-3xl transition-colors duration-300"
          style={{
            background:
              heroScope === "personal"
                ? "radial-gradient(circle, hsl(var(--personal) / 0.16) 0%, transparent 70%)"
                : "radial-gradient(circle, hsl(var(--business) / 0.18) 0%, transparent 70%)",
          }}
        />
        <div className="relative flex flex-col sm:flex-row sm:items-center justify-between gap-4">
          <div>
            <div className="overline flex items-center gap-2">
              <span
                className={`inline-block w-2 h-2 rounded-full ${
                  heroTone === "personal" ? "bg-personal" : "bg-business"
                }`}
              />
              {heroScope === "personal" ? "Personal" : "Business"} Net Balance ·{" "}
              {MONTH_LABELS_LONG[month - 1]}
            </div>
            <div
              className={`font-mono tabular text-3xl sm:text-4xl font-bold tracking-tight mt-2 ${
                heroTone === "personal" ? "text-personal" : "text-[#B45309]"
              }`}
            >
              <RollingINR value={heroData.net} sign />
            </div>
          </div>

          <div className="flex flex-wrap items-center gap-3 font-mono text-xs">
            <div className="px-3 py-1.5 rounded-md bg-income/10 text-income font-semibold">
              In: <RollingINR value={heroData.income} />
            </div>
            <div className="px-3 py-1.5 rounded-md bg-destructive/10 text-destructive font-semibold">
              Out: <RollingINR value={heroData.expense} />
            </div>
          </div>
        </div>
      </div>

      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-6 gap-4">
        <Kpi
          label="Total Income"
          rawValue={totals.income}
          sub={`Monthly · P ${formatINR(personal.income, { compact: true })} · B ${formatINR(business.income, { compact: true })}`}
          testId="kpi-income"
        />
        <Kpi
          label="Total Expense"
          rawValue={totals.expense}
          sub={`Monthly · P ${formatINR(personal.expense, { compact: true })} · B ${formatINR(business.expense, { compact: true })}`}
          testId="kpi-expense"
        />
        <Kpi
          label="Net · Personal"
          rawValue={personal.net}
          sign
          tone="personal"
          sub={`${personal.net >= 0 ? "Surplus" : "Deficit"} (FY: ${formatINR(yearlyTotals.personal_net, { compact: true, sign: true })})`}
          testId="kpi-net-personal"
        />
        <Kpi
          label="Net · Business"
          rawValue={business.net}
          sign
          tone="business"
          sub={`${business.net >= 0 ? "Surplus" : "Deficit"} (FY: ${formatINR(yearlyTotals.business_net, { compact: true, sign: true })})`}
          testId="kpi-net-business"
        />
        <Kpi
          label="Total to Collect"
          rawValue={totalToCollect}
          tone="personal"
          sub={`${pendingDebts.filter((d) => d.type === "to_collect").length} Pending IOUs`}
          testId="kpi-to-collect"
        />
        <Kpi
          label="Total to Pay"
          rawValue={totalToPay}
          tone="business"
          sub={`${pendingDebts.filter((d) => d.type === "to_pay").length} Pending IOUs`}
          testId="kpi-to-pay"
        />
      </div>

      {/* Charts row */}
      <div className="grid grid-cols-1 lg:grid-cols-3 gap-4 mt-6">
        <div className="lg:col-span-2 bg-card border border-border rounded-md p-6 depth-e1">
          <div className="flex items-center justify-between mb-4">
            <div>
              <div className="overline">Monthly Income vs Expense</div>
              <div className="font-display text-lg font-semibold tracking-tight mt-1">{fyLabel(fyStart)}</div>
            </div>
            <TrendingUp className="w-4 h-4 text-muted-foreground" />
          </div>
          <div className="h-[280px]">
            <ResponsiveContainer width="100%" height="100%">
              <BarChart
                data={barData}
                margin={{ top: 10, right: 10, left: -10, bottom: 0 }}
                onMouseMove={(state) => {
                  if (state && typeof state.activeTooltipIndex === "number") {
                    setHoveredBarIdx(state.activeTooltipIndex);
                  }
                }}
                onMouseLeave={() => setHoveredBarIdx(null)}
              >
                <CartesianGrid strokeDasharray="2 4" stroke={CHART.grid} vertical={false} />
                <XAxis dataKey="label" tick={{ fontSize: 11, fontFamily: "JetBrains Mono" }} stroke={CHART.axis} />
                <YAxis
                  tick={{ fontSize: 11, fontFamily: "JetBrains Mono" }}
                  stroke={CHART.axis}
                  tickFormatter={formatAxisTick}
                />
                <Tooltip
                  content={<GlassChartTooltip />}
                  cursor={{ fill: "hsl(var(--muted) / 0.45)", radius: 4 }}
                />
                <Legend wrapperStyle={{ fontSize: 12, fontFamily: "IBM Plex Sans" }} iconType="square" />
                <Bar
                  dataKey="income"
                  name="Income"
                  fill={CHART.income}
                  radius={[3, 3, 0, 0]}
                  maxBarSize={22}
                  isAnimationActive={!shouldReduceMotion}
                  animationDuration={450}
                >
                  {barData.map((_, i) => (
                    <Cell
                      key={`inc-${i}`}
                      fill={CHART.income}
                      fillOpacity={hoveredBarIdx === null || hoveredBarIdx === i ? 1 : 0.4}
                    />
                  ))}
                </Bar>
                <Bar
                  dataKey="expense"
                  name="Expense"
                  fill={CHART.expense}
                  radius={[3, 3, 0, 0]}
                  maxBarSize={22}
                  isAnimationActive={!shouldReduceMotion}
                  animationBegin={80}
                  animationDuration={450}
                >
                  {barData.map((_, i) => (
                    <Cell
                      key={`exp-${i}`}
                      fill={CHART.expense}
                      fillOpacity={hoveredBarIdx === null || hoveredBarIdx === i ? 1 : 0.4}
                    />
                  ))}
                </Bar>
              </BarChart>
            </ResponsiveContainer>
          </div>
        </div>

        <div className="bg-card border border-border rounded-md p-6 depth-e1">
          <div className="overline">Expense by Category</div>
          <div className="font-display text-lg font-semibold tracking-tight mt-1 mb-2">
            {MONTH_LABELS_LONG[month - 1]} {year}
          </div>
          <div className="h-[220px] relative">
            {pieData.length === 0 ? (
              <EmptyState
                variant="analytics"
                scope={heroScope}
                title="Charts need a few entries to draw."
                actionLabel={onAddEntry ? "Add entry" : undefined}
                onAction={onAddEntry}
                className="h-full border-none bg-transparent py-4"
              />
            ) : (
              <>
                <ResponsiveContainer width="100%" height="100%">
                  <PieChart>
                    <Pie
                      data={visiblePieData}
                      dataKey="value"
                      nameKey="name"
                      innerRadius={54}
                      outerRadius={82}
                      paddingAngle={2}
                      stroke="#fff"
                      strokeWidth={2}
                      activeIndex={activePieIdx ?? undefined}
                      activeShape={ActivePieSlice}
                      onMouseEnter={(_, idx) => setActivePieIdx(idx)}
                      onMouseLeave={() => setActivePieIdx(null)}
                      isAnimationActive={!shouldReduceMotion}
                    >
                      {visiblePieData.map((entry, i) => {
                        const colorIdx = pieData.findIndex((p) => p.name === entry.name);
                        return (
                          <Cell
                            key={entry.name}
                            fill={PIE_COLORS[(colorIdx >= 0 ? colorIdx : i) % PIE_COLORS.length]}
                          />
                        );
                      })}
                    </Pie>
                    <Tooltip content={<GlassChartTooltip />} />
                  </PieChart>
                </ResponsiveContainer>
                <div className="pointer-events-none absolute inset-0 flex flex-col items-center justify-center text-center px-4">
                  <span className="text-[10px] uppercase tracking-wider text-muted-foreground max-w-[92px] truncate">
                    {activeSlice ? activeSlice.name : "Total"}
                  </span>
                  <span className="font-mono tabular text-xs font-semibold text-foreground mt-0.5">
                    {formatINR(pieCenterAmount, { compact: true })}
                  </span>
                  <span className="font-mono text-[10px] text-muted-foreground">
                    {pieCenterShare}%
                  </span>
                </div>
              </>
            )}
          </div>
          {pieData.length > 0 && (
            <div className="mt-3 space-y-2 max-h-36 overflow-auto pr-1">
              {pieData.slice(0, 6).map((p, i) => {
                const hidden = hiddenCats.has(p.name);
                const share =
                  totalCategoryExpense > 0 && !hidden
                    ? p.value / totalCategoryExpense
                    : 0;
                const color = PIE_COLORS[i % PIE_COLORS.length];
                return (
                  <button
                    key={p.name}
                    type="button"
                    onClick={() => toggleCategory(p.name)}
                    className={`w-full flex items-center justify-between text-xs rounded px-1.5 py-1 transition-opacity hover:bg-muted/50 ${
                      hidden ? "opacity-40 line-through" : ""
                    }`}
                  >
                    <div className="flex items-center gap-2 min-w-0">
                      <ProgressRing
                        progress={share}
                        size={18}
                        strokeWidth={2.5}
                        color={color}
                      />
                      <span className="truncate">{p.name}</span>
                    </div>
                    <span className="font-mono tabular shrink-0 ml-2">
                      {formatINR(p.value, { compact: true })}
                    </span>
                  </button>
                );
              })}
            </div>
          )}
        </div>
      </div>

      <div className="bg-card border border-border rounded-md p-6 mt-4 depth-e1">
        <div className="flex flex-wrap items-center justify-between gap-3 mb-4">
          <div>
            <div className="overline">Net Trend</div>
            <div className="font-display text-lg font-semibold tracking-tight mt-1">{fyLabel(fyStart)}</div>
          </div>
          <div className="flex items-center gap-4 text-xs font-mono">
            <div className="px-2.5 py-1 rounded bg-muted/60 border border-border text-foreground tabular">
              <span className="text-muted-foreground mr-1.5">{activeScrub?.label}:</span>
              <span className="font-semibold">{formatINR(activeScrub?.net || 0, { sign: true })}</span>
            </div>
            {yearly?.totals?.total_net >= 0 ? (
              <span className="text-income flex items-center tabular">
                <ArrowUpRight className="w-3 h-3" />{" "}
                {formatINR(yearly?.totals?.total_net || 0, { compact: true })}
              </span>
            ) : (
              <span className="text-destructive flex items-center tabular">
                <ArrowDownRight className="w-3 h-3" />{" "}
                {formatINR(yearly?.totals?.total_net || 0, { compact: true })}
              </span>
            )}
          </div>
        </div>
        <div className="h-[220px]">
          <ResponsiveContainer width="100%" height="100%">
            <AreaChart
              data={lineData}
              margin={{ top: 10, right: 10, left: -10, bottom: 0 }}
              onMouseMove={(state) => {
                const payload = state?.activePayload?.[0]?.payload;
                if (payload) setScrubPoint(payload);
              }}
              onMouseLeave={() => setScrubPoint(null)}
            >
              <defs>
                <linearGradient id={CHART_IDS.netAreaGradient} x1="0" y1="0" x2="0" y2="1">
                  <stop offset="0%" stopColor={CHART.net} stopOpacity={0.2} />
                  <stop offset="100%" stopColor={CHART.net} stopOpacity={0} />
                </linearGradient>
                <filter id={CHART_IDS.netGlowFilter} x="-50%" y="-50%" width="200%" height="200%">
                  <feGaussianBlur stdDeviation="3" result="blur" />
                  <feMerge>
                    <feMergeNode in="blur" />
                    <feMergeNode in="SourceGraphic" />
                  </feMerge>
                </filter>
              </defs>
              <CartesianGrid strokeDasharray="2 4" stroke={CHART.grid} vertical={false} />
              <XAxis dataKey="label" tick={{ fontSize: 11, fontFamily: "JetBrains Mono" }} stroke={CHART.axis} />
              <YAxis
                tick={{ fontSize: 11, fontFamily: "JetBrains Mono" }}
                stroke={CHART.axis}
                tickFormatter={formatAxisTick}
              />
              <Tooltip content={<GlassChartTooltip sign />} />
              <Area
                type="monotone"
                dataKey="net"
                name="Net"
                stroke={CHART.net}
                strokeWidth={2}
                fill={`url(#${CHART_IDS.netAreaGradient})`}
                dot={{ r: 3, fill: CHART.net }}
                activeDot={{
                  r: 6,
                  fill: CHART.net,
                  stroke: "hsl(var(--card))",
                  strokeWidth: 2,
                  filter: `url(#${CHART_IDS.netGlowFilter})`,
                }}
                isAnimationActive={!shouldReduceMotion}
              />
            </AreaChart>
          </ResponsiveContainer>
        </div>
      </div>
    </section>
  );
}
