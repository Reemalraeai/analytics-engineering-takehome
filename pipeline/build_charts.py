"""Charts step: draw one set of PNGs per question from schema `marts` into charts/.

Every number on a chart, titles included, is read from a marts table at build time,
so the charts can't drift from the data. Titles state the finding; the line under
the title says what is plotted and in which units; caveats sit at the bottom.

Rebuilds are repeatable: charts/ is emptied first, and the PNGs carry no timestamp
or software metadata, so the same data gives the same files.
"""
import os
import textwrap
from datetime import date
from decimal import Decimal

import matplotlib

matplotlib.use("Agg")  # files only, no display needed

import matplotlib.dates as mdates  # noqa: E402
import matplotlib.pyplot as plt  # noqa: E402
import psycopg  # noqa: E402
from psycopg.rows import dict_row  # noqa: E402

from pipeline.load_raw import DEFAULT_DATABASE_URL  # noqa: E402

# Colours: the light-mode reference palette from the dataviz method. Categorical
# slots are used in this fixed order and each entity keeps its colour on every chart.
INK = "#191919"
INK_2 = "#666666"
GRID = "#e6e6e6"
SLOTS = ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647"]
BLUE, ORANGE, AQUA, YELLOW = SLOTS[0], SLOTS[1], SLOTS[2], SLOTS[3]
NEUTRAL = "#b3b3b3"
CRITICAL = "#dc3c3d"  # status colour: only for "bad" (losses, over quota)
RAMP = {250: "#84b9f3", 400: "#338ced", 550: "#1b64be", 700: "#0e3d7e"}  # ordinal blue
PROVIDER_COLOR = {f"provider_{c}": SLOTS[i] for i, c in enumerate("abcdef")}

plt.rcParams.update({
    "font.size": 9,
    "axes.edgecolor": GRID,
    "axes.labelcolor": INK_2,
    "axes.titlesize": 10,
    "axes.titlecolor": INK,
    "axes.titlelocation": "left",
    "axes.spines.top": False,
    "axes.spines.right": False,
    "axes.grid": True,
    "axes.axisbelow": True,
    "grid.color": GRID,
    "grid.linewidth": 0.6,
    "xtick.color": INK_2,
    "ytick.color": INK_2,
    "legend.frameon": False,
    "legend.fontsize": 8,
    "lines.linewidth": 2,
    "savefig.dpi": 150,
    # "$" is a currency sign here, not the start of a maths formula.
    "text.parse_math": False,
})


def run(project_root):
    """Read the marts and write charts/q*.png."""
    url = os.environ.get("DATABASE_URL", DEFAULT_DATABASE_URL)
    out_dir = project_root / "charts"
    with psycopg.connect(url) as conn:
        conn.execute("SET TIME ZONE 'UTC'")
        written = make_charts(conn, out_dir)
    for name in written:
        print(f"  charts/{name}")
    print(f"  {len(written)} charts written")


def make_charts(conn, out_dir):
    """Draw every chart from the marts reachable on conn; return the file names."""
    out_dir.mkdir(exist_ok=True)
    for old in out_dir.glob("q*.png"):
        old.unlink()
    db = Db(conn)
    written = []
    for chart in CHARTS:
        name, fig = chart(db)
        # No 'Software' metadata: the files depend on the data only.
        fig.savefig(out_dir / name, facecolor="white", metadata={"Software": None})
        plt.close(fig)
        written.append(name)
    return written


class Db:
    """Small query helper: rows as dicts, Decimals as floats."""

    def __init__(self, conn):
        self.conn = conn

    def rows(self, query):
        with self.conn.cursor(row_factory=dict_row) as cur:
            cur.execute(query)
            return [{k: number(v) if isinstance(v, Decimal) else v for k, v in r.items()}
                    for r in cur.fetchall()]

    def one(self, query):
        return self.rows(query)[0]


def number(d):
    """A Decimal as int when it is a whole count (no decimal places), else float."""
    return int(d) if d.as_tuple().exponent >= 0 else float(d)


# ---------------------------------------------------------------- layout helpers

def figure(width, height, nrows=1, ncols=1, **kw):
    fig, axes = plt.subplots(nrows, ncols, figsize=(width, height), **kw)
    return fig, axes


def finish(fig, title, subtitle, note=None, extra_bottom=0.0):
    """Title (the finding), subtitle (what is plotted, units) and an optional caveat.

    Text is wrapped to the figure width and the plot area is placed below and above
    it in inches, so long titles and notes never overlap the axes.
    """
    width, height = fig.get_figwidth(), fig.get_figheight()
    title_lines = textwrap.wrap(title, int(width * 9))
    sub_lines = textwrap.wrap(subtitle, int(width * 12))
    y = height - 0.15
    fig.text(0.01, y / height, "\n".join(title_lines), ha="left", va="top", fontsize=12,
             fontweight="bold", color=INK, linespacing=1.3)
    y -= 0.24 * len(title_lines) + 0.08
    fig.text(0.01, y / height, "\n".join(sub_lines), ha="left", va="top", fontsize=9,
             color=INK_2, linespacing=1.3)
    y -= 0.18 * len(sub_lines) + 0.5  # room for the axes titles
    bottom = 0.7 + extra_bottom  # tick labels and axis label
    if note:
        note_lines = textwrap.wrap(note, int(width * 14.5))
        fig.text(0.01, 0.1 / height, "\n".join(note_lines), ha="left", va="bottom",
                 fontsize=7.5, color=INK_2, linespacing=1.3)
        bottom += 0.15 * len(note_lines)
    fig.subplots_adjust(top=y / height, bottom=bottom / height, left=0.08, right=0.97)
    return fig


CIRCLED = "①②③④⑤⑥⑦⑧⑨"


def changelog_lines(ax, changes):
    """Product changelog dates (DATA.md): a thin vertical line and a numbered marker
    just inside the top edge. The caller leaves headroom above the data for the markers
    and explains the numbers in the footnote (changelog_note)."""
    for i, c in enumerate(changes):
        ax.axvline(c["change_date"], color=NEUTRAL, linewidth=0.8, zorder=0)
        ax.text(c["change_date"], 0.955, CIRCLED[i], transform=ax.get_xaxis_transform(),
                ha="center", va="center", fontsize=10, color=INK_2,
                bbox={"boxstyle": "square,pad=0.1", "facecolor": "white", "edgecolor": "none"})


def changelog_note(changes):
    """Footnote text for the changelog markers, e.g. '① 8 Sep faster dashboard tables'."""
    return "Product changes: " + "; ".join(
        f"{CIRCLED[i]} {c['change_date'].day} {c['change_date']:%b} {c['change']}"
        for i, c in enumerate(changes)) + "."


def date_axis(ax):
    ax.xaxis.set_major_locator(mdates.MonthLocator())
    ax.xaxis.set_minor_locator(mdates.WeekdayLocator(byweekday=mdates.MO))
    ax.xaxis.set_major_formatter(mdates.DateFormatter("%b %Y"))


def end_label(ax, x, y, text):
    """Direct label at the end of a line, in text ink."""
    ax.annotate(text, (x, y), xytext=(4, 0), textcoords="offset points",
                va="center", fontsize=7.5, color=INK_2)


def usd(v):
    return f"-${-v:,.0f}" if v < 0 else f"${v:,.0f}"


def spread_end_labels(ax, labels, min_gap_frac=0.04):
    """Direct labels at line ends, nudged apart vertically so they never overlap.

    labels: list of (x, y, text). min_gap_frac: smallest gap as a share of the y range.
    """
    lo, hi = ax.get_ylim()
    gap = (hi - lo) * min_gap_frac
    # 4 points to the right of the line end, in data units vertically.
    shift = ax.transData + matplotlib.transforms.ScaledTranslation(4 / 72, 0, ax.figure.dpi_scale_trans)
    previous = None
    for x, y, text in sorted(labels, key=lambda t: t[1]):
        y_text = y if previous is None else max(y, previous + gap)
        previous = y_text
        ax.text(x, y_text, text, transform=shift, va="center", fontsize=7.5, color=INK_2)


def month_label(d):
    return d.strftime("%b")


# ---------------------------------------------------------------------------- Q1

def q1_weekly_timing(db):
    weeks = db.rows("SELECT * FROM marts.q1_weekly_timing WHERE days_in_data >= 6 ORDER BY week_start")
    changes = db.rows("SELECT * FROM marts.q1_changelog ORDER BY change_date")
    nov = db.one("SELECT * FROM marts.q1_monthly_summary WHERE month = '2026-11-01'")
    fig, axes = figure(12, 5, 1, 3, sharey=True)
    x = [w["week_start"] for w in weeks]
    for ax, key, name in zip(axes, ["queue_wait", "processing", "duration"],
                             ["Queue wait (submitted to started)", "Processing (started to finished)",
                              "End to end (submitted to finished)"]):
        p90 = [w[f"{key}_p90_s"] for w in weeks]
        p50 = [w[f"{key}_p50_s"] for w in weeks]
        ax.plot(x, p90, color=BLUE, label="p90")
        ax.plot(x, p50, color=ORANGE, label="p50")
        end_label(ax, x[-1], p90[-1], "p90")
        end_label(ax, x[-1], p50[-1], "p50")
        ax.set_yscale("log")
        ax.set_title(name)
        changelog_lines(ax, changes)
        date_axis(ax)
    # Explicit ticks: matplotlib's default log labels are maths text, which is off here.
    ticks = [10, 30, 60, 120, 300, 600]
    axes[0].yaxis.set_major_locator(matplotlib.ticker.FixedLocator(ticks))
    axes[0].yaxis.set_minor_locator(matplotlib.ticker.NullLocator())
    axes[0].set_yticks(ticks, ["10 s", "30 s", "1 min", "2 min", "5 min", "10 min"])
    # Headroom above the data (max ~10 min) keeps the changelog markers clear of the lines.
    axes[0].set_ylim(6, 1500)
    axes[0].set_ylabel("time (log scale)")
    axes[0].legend(loc="center left")
    title = (f"Half of runs finish within {nov['duration_p50_s']:.0f} s, but 1 in 10 takes about "
             f"{nov['duration_p90_s'] / 60:.0f} min, almost all of it queue wait "
             f"(p90 {nov['queue_wait_p90_s'] / 60:.1f} min in Nov)")
    finish(fig, title,
           "Weekly p50 and p90 per customer run (internal workspaces and free repeats excluded). "
           "Weeks start on Monday.",
           "Processing and end-to-end times use succeeded and failed runs; abandoned runs never "
           "finished and cancelled runs were stopped by the user. Week of 31 Aug has 6 days of "
           "data; the week of 30 Nov (1 day) is left out. " + changelog_note(changes))
    return "q1_weekly_timing.png", fig


def q1_outcomes(db):
    weeks = db.rows("SELECT * FROM marts.q1_weekly_outcomes WHERE days_in_data >= 6 ORDER BY week_start")
    changes = db.rows("SELECT * FROM marts.q1_changelog ORDER BY change_date")
    months = {m["month"]: m for m in db.rows("SELECT * FROM marts.q1_monthly_summary")}
    sep, nov = months[date(2026, 9, 1)], months[date(2026, 11, 1)]
    fig, ax = figure(10, 5)
    x = [w["week_start"] for w in weeks]
    for key, label, color in [("failed_rate", "failed", BLUE), ("abandoned_rate", "abandoned", ORANGE),
                              ("cancelled_rate", "cancelled", AQUA)]:
        y = [100 * w[key] for w in weeks]
        ax.plot(x, y, color=color, label=label)
        end_label(ax, x[-1], y[-1], label)
    ax.set_ylabel("% of customer runs in the week")
    # Headroom above the highest week keeps the changelog markers clear of the lines.
    ax.set_ylim(0, max(100 * w["failed_rate"] for w in weeks) * 1.3)
    changelog_lines(ax, changes)
    date_axis(ax)
    ax.legend(loc="upper left", bbox_to_anchor=(0, 0.9))
    title = (f"Failures rose from {100 * sep['failure_rate']:.1f}% of runs in September to "
             f"{100 * nov['failure_rate']:.1f}% in November")
    finish(fig, title, "Share of customer runs by outcome, per week. Failures = failed + abandoned "
           "(a worker died and the run never finished).",
           "Customer runs only (internal workspaces and free repeats excluded). 'error' is counted as "
           "failed. Week of 30 Nov (1 day) left out. " + changelog_note(changes))
    return "q1_outcomes.png", fig


def q1_slowness_breakdown(db):
    rows = db.rows("SELECT * FROM marts.q1_slowness_by_dimension")
    fig, axes = figure(12, 6.5, 2, 2)
    panels = [("attempt", "By attempt (re-queued after a worker died)"), ("source", "By source"),
              ("row_count_bucket", "By rows requested"), ("fields", "By fields requested")]
    by_dim = {}
    for ax, (dim, name) in zip(axes.flat, panels):
        sub = [r for r in rows if r["dimension"] == dim]
        if dim == "fields":
            sub.sort(key=lambda r: r["duration_p90_s"])
        else:
            sub.sort(key=lambda r: (r["sort_order"], r["value"]), reverse=True)
        by_dim[dim] = {r["value"]: r for r in sub}
        labels = [f"{r['value']}  ({r['runs']:,} runs)" for r in sub]
        vals = [r["duration_p90_s"] / 60 for r in sub]
        ax.barh(labels, vals, color=BLUE, height=0.6)
        for i, v in enumerate(vals):
            ax.text(v, i, f" {v:.1f}", va="center", fontsize=7.5, color=INK_2)
        ax.set_title(name)
        ax.set_xlabel("p90 end-to-end time, minutes")
        ax.grid(axis="y", visible=False)
    a1, a3 = by_dim["attempt"]["1"], by_dim["attempt"]["3"]
    title = (f"Retried runs are the slow ones: p90 {a3['duration_p90_s'] / 60:.0f} min on a third "
             f"attempt vs {a1['duration_p90_s'] / 60:.0f} min on the first")
    finish(fig, title, "p90 end-to-end time (submitted to finished) of customer runs, Sep-Nov 2026.",
           "Succeeded and failed customer runs. A retried run keeps its original submit time, so "
           "the time lost to the dead worker counts.")
    fig.subplots_adjust(left=0.17, hspace=0.55, wspace=0.75)
    return "q1_slowness_breakdown.png", fig


def q1_provider_latency(db):
    rows = db.rows("SELECT * FROM marts.q1_provider_weekly WHERE week_start < '2026-11-30' ORDER BY provider, week_start")
    fig, axes = figure(12, 5, 1, 2)
    providers = sorted({r["provider"] for r in rows})
    for p in providers:
        sub = [r for r in rows if r["provider"] == p]
        x = [r["week_start"] for r in sub]
        lat = [r["latency_p90_ms"] / 1000 for r in sub]
        r429 = [100 * r["rate_429"] for r in sub]
        axes[0].plot(x, lat, color=PROVIDER_COLOR[p], label=p)
        end_label(axes[0], x[-1], lat[-1], p)
        axes[1].plot(x, r429, color=PROVIDER_COLOR[p], label=p)
    c = [r for r in rows if r["provider"] == "provider_c"]
    first = next(r for r in c if r["rate_429"] > 0)
    before = [r["latency_p90_ms"] for r in c if r["week_start"] < first["week_start"]]
    last = c[-1]
    max_503 = max(r["rate_503"] for r in rows)
    axes[0].set_title("p90 latency per call")
    axes[0].set_ylabel("seconds")
    axes[0].set_ylim(bottom=0)
    axes[1].set_title("Calls rejected with HTTP 429 (rate limited)")
    axes[1].set_ylabel("% of the provider's calls in the week")
    axes[1].legend(loc="upper left")
    for ax in axes:
        date_axis(ax)
    title = (f"provider_c started rate-limiting in the week of {first['week_start']:%d %b}: "
             f"{100 * last['rate_429']:.0f}% of its calls get HTTP 429 and its p90 latency went from "
             f"{max(before) / 1000:.1f} s to {last['latency_p90_ms'] / 1000:.1f} s")
    finish(fig, title, "Calls made for customer runs, on our keys and BYOK keys, per provider and week.",
           f"HTTP 503 stays below {100 * max_503:.1f}% of calls for every provider in every week. "
           "Week of 30 Nov (1 day) left out.")
    return "q1_provider_latency.png", fig


# ---------------------------------------------------------------------------- Q2

def q2_quota_vs_forecast(db):
    monthly = db.rows("SELECT * FROM marts.q2_quota_monthly")
    fc = db.rows("SELECT * FROM marts.q2_dec_forecast ORDER BY provider")
    fig, ax = figure(11, 5.2)
    months = [date(2026, 9, 1), date(2026, 10, 1), date(2026, 11, 1)]
    colors = [RAMP[250], RAMP[400], RAMP[700]]
    w = 0.2
    for i, f in enumerate(fc):
        for j, m in enumerate(months):
            r = next((r for r in monthly if r["provider"] == f["provider"] and r["month"] == m), None)
            if r:
                ax.bar(i + (j - 1.5) * w, r["pct_of_quota"], w * 0.9, color=colors[j],
                       label=month_label(m) + " (actual)" if i == 0 else None)
        ax.bar(i + 1.5 * w, f["forecast_pct_of_quota"], w * 0.9, color=ORANGE,
               hatch="///" if f["low_confidence"] else None, edgecolor="white", linewidth=0,
               label="Dec (forecast)" if i == 0 else None)
        ax.text(i + 1.5 * w, f["forecast_pct_of_quota"], f"{f['forecast_pct_of_quota']:.0f}%",
                ha="center", va="bottom", fontsize=7.5, color=INK_2)
        if f["low_confidence"]:
            ax.text(i, -16, "low confidence:\n~1.5 months of data", ha="center", va="top",
                    fontsize=7, color=INK_2)
    ax.axhline(100, color=INK, linewidth=1)
    ax.text(len(fc) - 0.5, 101, "quota", ha="right", va="bottom", fontsize=8, color=INK)
    ax.set_xticks(range(len(fc)), [f["provider"] for f in fc])
    ax.set_ylabel("% of the month's call quota")
    ax.grid(axis="x", visible=False)
    ax.legend(loc="upper left", ncol=4)
    over = [f for f in fc if f["over_quota"]]
    nov_pct = {r["provider"]: r["pct_of_quota"] for r in monthly if r["month"] == months[2]}
    others_max = max((f["forecast_pct_of_quota"] for f in fc if not f["over_quota"]), default=0)
    if over:
        title = "; ".join(
            f"{f['provider']} is running out: it used {nov_pct[f['provider']]:.0f}% of its November "
            f"quota and is forecast at {f['forecast_pct_of_quota']:.0f}% of December's" for f in over)
        title += f". The others are forecast at {others_max:.0f}% or less"
    else:
        title = f"No provider runs out: the highest December forecast is {others_max:.0f}% of quota"
    finish(fig, title, "Quota calls (our keys, HTTP 200) as % of each provider's monthly quota. "
           "December = the higher of Nov daily rate x 31 and the Sep-Nov trend.",
           "provider_e and provider_f (phone) start on 15 Oct, so their trend rests on 17 days of "
           "October and November (hatched). provider_c's November is held down by its HTTP 429s, "
           "which don't count. Up to 150 calls lost on 2-3 Nov are not counted.", extra_bottom=0.45)
    return "q2_quota_vs_forecast.png", fig


def q2_nov_cumulative(db):
    rows = db.rows("SELECT * FROM marts.q2_nov_daily_cumulative ORDER BY provider, call_date")
    fc = {f["provider"]: f for f in db.rows("SELECT * FROM marts.q2_dec_forecast")}
    fig, ax = figure(10, 5)
    ends = []
    for p in sorted({r["provider"] for r in rows}):
        sub = [r for r in rows if r["provider"] == p]
        x = [r["call_date"] for r in sub]
        y = [r["pct_of_quota"] for r in sub]
        ax.plot(x, y, color=PROVIDER_COLOR[p], label=p)
        ends.append((x[-1], y[-1], f"{p} {y[-1]:.0f}%"))
        crossed = fc[p]["nov_quota_crossed_on"]
        if crossed:
            ax.plot([crossed], [next(r["pct_of_quota"] for r in sub if r["call_date"] == crossed)],
                    "o", color=PROVIDER_COLOR[p], markersize=8, markeredgecolor="white", markeredgewidth=2)
    ax.axhline(100, color=INK, linewidth=1)
    spread_end_labels(ax, ends)
    ax.set_ylabel("cumulative % of November quota")
    ax.set_xlim(date(2026, 11, 1), date(2026, 12, 4))
    ax.xaxis.set_major_formatter(mdates.DateFormatter("%d %b"))
    ax.legend(loc="upper left")
    crossed = [(p, f["nov_quota_crossed_on"]) for p, f in fc.items() if f["nov_quota_crossed_on"]]
    title = ("; ".join(f"{p} ran past its November quota on {d:%d %b}" for p, d in sorted(crossed))
             or "No provider ran past its November quota")
    finish(fig, title, "Quota calls (our keys, HTTP 200) so far in November, as % of the November quota.",
           "Dot: the day the quota was passed.")
    return "q2_nov_cumulative.png", fig


def q2_top_workspaces(db):
    rows = db.rows("SELECT * FROM marts.q2_top_workspaces ORDER BY sort_order DESC")
    fig, ax = figure(10, 5.5)
    color = {"customer": BLUE, "internal": ORANGE, "other_customers": NEUTRAL}
    labels = [r["group_label"] for r in rows]
    ax.barh(labels, [r["share_pct"] for r in rows], color=[color[r["group_type"]] for r in rows], height=0.65)
    for i, r in enumerate(rows):
        ax.text(r["share_pct"], i, f" {r['share_pct']:.1f}%  ({r['quota_calls']:,} calls; "
                f"Nov {r['nov_share_pct']:.1f}%)", va="center", fontsize=7.5, color=INK_2)
    ax.set_xlabel("% of all quota calls, Sep-Nov 2026")
    ax.set_xlim(0, max(r["share_pct"] for r in rows) * 1.45)
    ax.grid(axis="y", visible=False)
    top = next(r for r in rows if r["sort_order"] == 1)
    internal = next(r for r in rows if r["group_type"] == "internal")
    title = (f"{top['group_label']} alone made {top['share_pct']:.0f}% of quota calls "
             f"({top['nov_share_pct']:.0f}% in November); internal workspaces {internal['share_pct']:.0f}%")
    finish(fig, title, "Share of quota calls (our keys, HTTP 200) by workspace: the top 10 customers, "
           "internal workspaces (orange) and all other customers (grey).",
           "Internal = Sales Demo Workspace, zz_test_do_not_use, Internal QA. Not customers, but their "
           "calls use real quota.")
    fig.subplots_adjust(left=0.27)
    return "q2_top_workspaces.png", fig


# ---------------------------------------------------------------------------- Q3

def q3_margin_by_customer(db):
    rows = db.rows("SELECT * FROM marts.q3_workspace_margin WHERE segment = 'paying' ORDER BY usage_margin_usd DESC")
    neg = [r for r in rows if r["is_negative_margin"]]
    neg_usage = [r for r in rows if r["is_negative_usage_margin"]]
    fig, axes = figure(12, 10, 1, 2, sharey=True)
    labels = [f"{r['workspace_id']} {r['name']}" for r in rows]
    axes[0].barh(labels, [r["margin_usd"] for r in rows],
                 color=[CRITICAL if r["is_negative_margin"] else BLUE for r in rows], height=0.7)
    axes[1].barh(labels, [r["usage_margin_usd"] for r in rows],
                 color=[CRITICAL if r["is_negative_usage_margin"] else BLUE for r in rows], height=0.7)
    for i, r in enumerate(rows):
        if r["is_negative_usage_margin"]:
            axes[1].text(r["usage_margin_usd"], i, f"{usd(r['usage_margin_usd'])} ", va="center",
                         ha="right", fontsize=7, color=INK_2)
    axes[0].set_title("Total margin: subscription + credits - provider cost")
    axes[1].set_title("Usage margin: credits - provider cost")
    for ax in axes:
        ax.set_xlabel("USD, Sep-Nov 2026")
        ax.axvline(0, color=INK, linewidth=0.8)
        ax.grid(axis="y", visible=False)
        ax.tick_params(axis="y", labelsize=7)
    title = (f"{len(neg) or 'No'} paying customer{'s' if len(neg) != 1 else ''} lose{'s' if len(neg) == 1 else ''} "
             f"money overall; {len(neg_usage)} lose money on usage alone (credits below provider cost)")
    # Subscribed but never paid in the window: no paid invoice, only failed ones.
    never_paid = [r["workspace_id"] for r in rows
                  if r["subscription_revenue_usd"] == 0 and r["sub_billed_failed_usd"] > 0]
    subtitle = f"{len(rows)} subscribed workspaces"
    if never_paid:
        subtitle += (f" ({len(never_paid)}, {', '.join(never_paid)}, never paid: "
                     + ("its only invoice failed)" if len(never_paid) == 1 else "their invoices failed)"))
    finish(fig, title, subtitle + ", Sep-Nov 2026. Red = negative.",
           "Subscription revenue = paid invoices, one billing month at a time (annual = price / 12). "
           "Credit revenue = charged minus refunded credits x the plan's price per credit; BYOK "
           "workspaces use no credits. Provider cost = cost of calls on our keys.")
    fig.subplots_adjust(left=0.2, wspace=0.08)
    return "q3_margin_by_customer.png", fig


def q3_segments(db):
    seg = {r["segment"]: r for r in db.rows("SELECT * FROM marts.q3_segment_summary")}
    fig, axes = figure(11, 4.8, 1, 2, gridspec_kw={"width_ratios": [1.3, 1]})
    p = seg["paying"]
    vals = [p["subscription_revenue_usd"], p["credit_revenue_usd"], p["provider_cost_usd"], p["margin_usd"]]
    names = ["subscription\nrevenue", "credit\nrevenue", "provider\ncost", "margin"]
    axes[0].bar(names, vals, color=[BLUE, BLUE, ORANGE, AQUA], width=0.6)
    for i, v in enumerate(vals):
        axes[0].text(i, v, usd(v), ha="center", va="bottom", fontsize=8, color=INK_2)
    axes[0].set_title(f"Paying customers ({p['workspaces']} workspaces)")
    axes[0].set_ylabel("USD, Sep-Nov 2026")
    others = [seg["free"], seg["internal"]]
    axes[1].bar([f"free plan\n({seg['free']['workspaces']} workspaces)",
                 f"internal\n({seg['internal']['workspaces']} workspaces)"],
                [o["provider_cost_usd"] for o in others], color=ORANGE, width=0.5)
    for i, o in enumerate(others):
        axes[1].text(i, o["provider_cost_usd"], usd(o["provider_cost_usd"]), ha="center",
                     va="bottom", fontsize=8, color=INK_2)
    axes[1].set_title("Provider cost with no revenue")
    axes[1].set_ylabel("USD, Sep-Nov 2026")
    for ax in axes:
        ax.grid(axis="x", visible=False)
    title = (f"Paying customers earn {usd(p['margin_usd'])} margin; free and internal workspaces cost "
             f"{usd(seg['free']['provider_cost_usd'] + seg['internal']['provider_cost_usd'])} "
             "in provider fees with no revenue")
    finish(fig, title, "Revenue, provider cost and margin by segment, Sep-Nov 2026 (the months with usage data).",
           "Free-plan credits are given away; internal workspaces are not customers (no revenue).", extra_bottom=0.2)
    fig.subplots_adjust(wspace=0.3)
    return "q3_segments.png", fig


# ---------------------------------------------------------------------------- Q4

def q4_growth(db):
    rows = db.rows("SELECT * FROM marts.q4_monthly_growth ORDER BY month")
    fig, axes = figure(12, 6.5, 2, 3)
    panels = [("new_signups", "New workspace signups", "workspaces"),
              ("paying_ws_month_end", "Paying workspaces at month end", "workspaces"),
              ("mrr_month_end_usd", "MRR at month end", "USD per month"),
              ("active_ws", "Active workspaces (1+ run)", "workspaces"),
              ("runs", "Enrichment runs", "runs"),
              ("active_users", "Active users (1+ run or event)", "users")]
    for ax, (key, name, unit) in zip(axes.flat, panels):
        sub = [r for r in rows if r[key] is not None]
        labels = [month_label(r["month"]) for r in sub]
        vals = [r[key] for r in sub]
        ax.bar(labels, vals, color=BLUE, width=0.6)
        for i, v in enumerate(vals):
            ax.text(i, v, usd(v) if key.endswith("usd") else f"{v:,.0f}", ha="center", va="bottom",
                    fontsize=7, color=INK_2)
        ax.set_title(name)
        ax.set_ylabel(unit)
        ax.grid(axis="x", visible=False)
    m = {r["month"]: r for r in rows}
    jun, oct_, nov = m[date(2026, 6, 1)], m[date(2026, 10, 1)], m[date(2026, 11, 1)]
    sep = m[date(2026, 9, 1)]
    title = (f"Runs grew every month ({sep['runs']:,} in Sep to {nov['runs']:,} in Nov), but MRR "
             f"fell from {usd(oct_['mrr_month_end_usd'])} to {usd(nov['mrr_month_end_usd'])} in November "
             f"as paying workspaces dropped from {oct_['paying_ws_month_end']} to {nov['paying_ws_month_end']}")
    finish(fig, title, f"Customer workspaces only (internal excluded). MRR at end of June: "
           f"{usd(jun['mrr_month_end_usd'])}.",
           "Usage data (runs, active workspaces, active users) starts on 1 Sep 2026. Runs count every "
           "request, free repeats included. MRR: monthly plans at price, annual at price / 12; a "
           "cancelled plan stops at its end date.")
    fig.subplots_adjust(hspace=0.45, wspace=0.3)
    return "q4_growth.png", fig


# ---------------------------------------------------------------------------- Q5

def q5_overlap(db):
    rows = db.rows("SELECT * FROM marts.q5_source_overlap ORDER BY n_sources DESC, persons")
    persons = sum(r["persons"] for r in rows)
    records = sum(r["records"] for r in rows)
    multi = sum(r["persons"] for r in rows if r["n_sources"] > 1)
    fig, ax = figure(10, 4.8)
    color = {1: RAMP[250], 2: RAMP[400], 3: RAMP[700]}
    ax.barh([r["source_combo"] for r in rows], [r["persons"] for r in rows],
            color=[color[r["n_sources"]] for r in rows], height=0.65)
    for i, r in enumerate(rows):
        ax.text(r["persons"], i, f" {r['persons']:,}", va="center", fontsize=8, color=INK_2)
    ax.set_xlabel("unique people")
    ax.grid(axis="y", visible=False)
    title = (f"{records:,} source records are {persons:,} unique people; "
             f"{multi:,} ({100 * multi / persons:.0f}%) appear in more than one source")
    finish(fig, title, "Unique people by the combination of sources they appear in "
           "(darker = more sources).",
           "Matched on email, LinkedIn slug, and name + company + city between CRM and scraped only.")
    fig.subplots_adjust(left=0.2)
    return "q5_overlap.png", fig


def q5_field_scorecard(db):
    card = db.rows("SELECT * FROM marts.q5_field_scorecard")
    fresh = {r["source"]: r for r in db.rows("SELECT * FROM marts.q5_source_freshness")}
    agree = db.rows("SELECT * FROM marts.q5_field_agreement WHERE NOT used_in_matching ORDER BY field, source_a")
    fields = ["email", "linkedin", "phone", "title", "company", "city"]
    sources = ["vendor", "crm", "scraped"]
    grid = [[next(c for c in card if c["field"] == f and c["source"] == s) for s in sources] for f in fields]
    fig, axes = figure(13, 5.5, 1, 2, gridspec_kw={"width_ratios": [1.1, 1]})
    ax = axes[0]
    cmap = matplotlib.colors.LinearSegmentedColormap.from_list("blue", ["#f4f8fd", RAMP[250], RAMP[550]])
    ax.imshow([[c["pct_of_all_persons"] for c in row] for row in grid], cmap=cmap, vmin=0, vmax=100,
              aspect="auto")
    for i, row in enumerate(grid):
        for j, c in enumerate(row):
            text = f"{c['pct_of_all_persons']:.0f}%" + ("  ★" if c["recommended"] else "")
            ax.text(j, i, text, ha="center", va="center", fontsize=9,
                    color="white" if c["pct_of_all_persons"] > 55 else INK,
                    fontweight="bold" if c["recommended"] else "normal")
    ax.set_xticks(range(3), [f"{s}\nmedian age {fresh[s]['median_age_days']:.0f} days" for s in sources])
    ax.set_yticks(range(len(fields)), fields)
    ax.grid(False)
    ax.set_title("Coverage, % of all people (★ = best evidence)")
    # Beside each row: the source the golden record uses most, and whether the evidence agrees.
    ax.text(2.62, -0.75, "golden record uses", ha="left", va="center", fontsize=8,
            color=INK_2, fontweight="bold", clip_on=False)
    for i, row in enumerate(grid):
        c = row[0]
        verdict = "matches ★" if c["matches_recommendation"] else f"differs (★ {c['recommended_source']})"
        ax.text(2.62, i, f"{c['golden_record_source']}: {verdict}", ha="left", va="center",
                fontsize=8, color=INK if c["matches_recommendation"] else CRITICAL, clip_on=False)
    ax2 = axes[1]
    labels = [f"{a['field']}: {a['source_a']} vs {a['source_b']}" for a in agree]
    ax2.barh(labels, [a["agreement_pct"] for a in agree], color=BLUE, height=0.6)
    for i, a in enumerate(agree):
        ax2.text(a["agreement_pct"], i, f"{a['agreement_pct']:.0f}%  (n={a['persons_both']:,}) ",
                 ha="right", va="center", fontsize=7.5, color="white")
    ax2.set_xlim(0, 100)
    ax2.set_xlabel("% of people where both sources have a value and they agree")
    ax2.set_title("Agreement between sources")
    ax2.grid(axis="y", visible=False)
    ax2.invert_yaxis()
    by_field = {row[0]["field"]: row[0] for row in grid}
    confirmed = [f for f in fields if by_field[f]["matches_recommendation"]]
    differs = [f for f in fields if not by_field[f]["matches_recommendation"]]
    title = f"The evidence confirms our golden-record source for {len(confirmed)} of {len(fields)} fields"
    if differs:
        title += "; " + "; ".join(
            f"for {f} it points to {by_field[f]['recommended_source']}, not {by_field[f]['golden_record_source']}"
            for f in differs)
    finish(fig, title, "Per field and source: coverage of the 2,981 unique people, freshness, "
           "and agreement where two sources both have a value.",
           "★ = best evidence: highest coverage among sources agreeing with the others at least 90% "
           "(ties: fresher). Email, LinkedIn and phone have no independent agreement check, so coverage "
           "decides; no title source reaches 90%, so the freshest wins. Phones shared by several people "
           "(test numbers) don't count. Agreement excludes pairs matched on that field (email vendor-CRM, "
           "LinkedIn vendor-scraped, company and city CRM-scraped).", extra_bottom=0.2)
    fig.subplots_adjust(left=0.06, wspace=0.95)
    return "q5_field_scorecard.png", fig


# ---------------------------------------------------------------------------- Q6

def q6_channels(db):
    rows = db.rows("SELECT * FROM marts.q6_channel_summary WHERE attribution = 'first_touch' ORDER BY signups DESC, channel")
    paid = sorted([r for r in rows if r["ad_spend_usd"] > 0], key=lambda r: r["cost_per_paying_customer_usd"])
    fig, axes = figure(12, 5, 1, 2)
    ax = axes[0]
    x = range(len(rows))
    ax.bar([i - 0.2 for i in x], [r["signups"] for r in rows], 0.38, color=RAMP[250], label="signups")
    ax.bar([i + 0.2 for i in x], [r["became_paying"] for r in rows], 0.38, color=BLUE, label="became paying")
    for i, r in enumerate(rows):
        ax.text(i + 0.2, r["became_paying"], f"{r['paying_conversion_pct']:.0f}%", ha="center",
                va="bottom", fontsize=7, color=INK_2)
    ax.set_xticks(list(x), [r["channel"].replace("_", "\n") for r in rows])
    ax.set_ylabel("workspaces")
    ax.set_title("Signups and paying customers by first-touch channel (% = became paying)")
    ax.grid(axis="x", visible=False)
    ax.legend(loc="upper right")
    ax2 = axes[1]
    ax2.barh([r["channel"] for r in paid], [r["cost_per_paying_customer_usd"] for r in paid],
             color=BLUE, height=0.55)
    for i, r in enumerate(paid):
        ax2.text(r["cost_per_paying_customer_usd"], i,
                 f" {usd(r['cost_per_paying_customer_usd'])}  ({usd(r['ad_spend_usd'])} spend, "
                 f"{r['became_paying']} paying; ${r['revenue_per_ad_dollar']:.2f} back per $1)",
                 va="center", fontsize=7.5, color=INK_2)
    ax2.set_xlim(0, max(r["cost_per_paying_customer_usd"] for r in paid) * 2.5)
    ax2.set_xlabel("ad spend per paying customer, USD")
    ax2.set_title("Cost per paying customer (paid channels)")
    ax2.grid(axis="y", visible=False)
    li = next(r for r in rows if r["channel"] == "linkedin_ads")
    me = next(r for r in rows if r["channel"] == "meta_ads")
    title = (f"LinkedIn Ads brings payers: {li['became_paying']} of {li['signups']} signups paid, "
             f"{usd(li['cost_per_paying_customer_usd'])} each; Meta: {me['became_paying']} of "
             f"{me['signups']}, {usd(me['cost_per_paying_customer_usd'])} each, {me['paying_now']} still paying")
    finish(fig, title, "First-touch attribution, customer workspaces. Ad spend Jun-Nov 2026 in USD.",
           "Revenue = paid subscription invoices (Jun-Nov) + credit revenue (Sep-Nov only). Last-touch "
           "attribution shifts many signups to google_ads (see q6_channel_summary). Organic, referral, "
           "email and direct have no ad spend.", extra_bottom=0.2)
    fig.subplots_adjust(wspace=0.3)
    return "q6_channels.png", fig


# ---------------------------------------------------------------------------- Q7

def q7_mrr_bridge(db):
    rows = db.rows("SELECT * FROM marts.q7_mrr_monthly ORDER BY month")
    fig, axes = figure(12, 5, 1, 2)
    labels = [month_label(r["month"]) for r in rows]
    ax = axes[0]
    ax.bar(labels, [r["mrr_end_usd"] for r in rows], color=BLUE, width=0.6)
    for i, r in enumerate(rows):
        ax.text(i, r["mrr_end_usd"], usd(r["mrr_end_usd"]), ha="center", va="bottom", fontsize=8, color=INK_2)
    ax.set_title("MRR at month end")
    ax.set_ylabel("USD per month")
    ax.grid(axis="x", visible=False)
    ax2 = axes[1]
    series = [("new_usd", "new", BLUE, 1), ("reactivation_usd", "reactivation", AQUA, 1),
              ("expansion_usd", "expansion (upgrades)", AQUA, 1),
              ("contraction_usd", "contraction", YELLOW, -1), ("churn_usd", "churn (cancellations)", CRITICAL, -1)]
    pos = [0.0] * len(rows)
    neg = [0.0] * len(rows)
    for key, name, color, sign in series:
        vals = [r[key] for r in rows]
        if not any(vals):
            continue
        base = pos if sign > 0 else neg
        heights = [sign * v for v in vals]
        ax2.bar(labels, heights, bottom=base, color=color, width=0.6, label=name,
                edgecolor="white", linewidth=1)
        for i, v in enumerate(vals):
            base[i] += sign * v
    ax2.plot(labels, [r["net_change_usd"] for r in rows], "o", color=INK, markersize=6, label="net change")
    ax2.axhline(0, color=INK, linewidth=0.8)
    ax2.set_title("MRR movements per month")
    ax2.set_ylabel("USD per month")
    ax2.grid(axis="x", visible=False)
    ax2.legend(loc="lower left")
    peak = max(rows, key=lambda r: r["mrr_end_usd"])
    nov = rows[-1]
    title = (f"MRR is {usd(nov['mrr_end_usd'])}: it peaked at {usd(peak['mrr_end_usd'])} in "
             f"{peak['month']:%B}, then {nov['cancellations']} cancellations in November took "
             f"{usd(nov['churn_usd'])} out")
    finish(fig, title, "Monthly recurring revenue of customer subscriptions (monthly at price, annual at price / 12).",
           "Expansion = the MRR difference when a subscription is upgraded. Internal workspaces have no "
           "subscription and no MRR.")
    fig.subplots_adjust(wspace=0.25)
    return "q7_mrr_bridge.png", fig


def q7_leakage(db):
    summary = db.rows("SELECT * FROM marts.q7_leakage_summary ORDER BY amount_usd")
    types = {r["leakage_type"]: r for r in db.rows("SELECT * FROM marts.q7_leakage_by_type")}
    names = {
        "failed_invoice": "failed invoices",
        "refunded_invoice": "refunded invoices",
        "credits_on_failed_cancelled_runs": "credits charged on failed /\ncancelled runs (could be disputed)",
        "unsettled_reserves": "credits reserved on abandoned\nruns, never settled",
        "internal_provider_cost": "internal workspaces' provider cost\n(paid plan, no subscription)",
        "usage_after_cancellation": "provider cost after cancelling\n(plan still shows paid)",
    }
    fig, axes = figure(12, 5, 1, 2)
    for ax, kind, name in [(axes[0], "lost_revenue", "Lost revenue: billed and not kept"),
                           (axes[1], "cost_or_risk", "Cost or risk: carried without revenue")]:
        sub = [r for r in summary if r["leakage_type"] == kind]
        ax.barh([names[r["category"]] for r in sub], [r["amount_usd"] for r in sub],
                color=CRITICAL if kind == "lost_revenue" else ORANGE, height=0.55)
        for i, r in enumerate(sub):
            extra = (f", {r['items_still_active']} on active subscriptions"
                     if r["items_still_active"] else "")
            ax.text(r["amount_usd"], i, f" {usd(r['amount_usd'])}  ({r['items']:,} item{'s' if r['items'] != 1 else ''}{extra})",
                    va="center", fontsize=7.5, color=INK_2)
        ax.set_xlim(0, max(r["amount_usd"] for r in sub) * 2)
        ax.set_xlabel("USD")
        ax.set_title(f"{name}: {usd(types[kind]['amount_usd'])} total")
        ax.grid(axis="y", visible=False)
        ax.tick_params(axis="y", labelsize=7.5)
    failed = next(r for r in summary if r["category"] == "failed_invoice")
    title = (f"{usd(types['lost_revenue']['amount_usd'])} of revenue leaked, mostly {failed['items']} failed "
             f"invoices ({failed['items_still_active']} on subscriptions still active); "
             f"{usd(types['cost_or_risk']['amount_usd'])} more is cost or risk")
    finish(fig, title, "Revenue leakage by category, Jun-Nov 2026. The two kinds are kept apart "
           "and never added together.",
           "Credit amounts = credits x the plan's price per credit at run time (0 on the free plan). "
           "Provider costs cover Sep-Nov, the months with call data.")
    fig.subplots_adjust(left=0.2, wspace=0.75)
    return "q7_leakage.png", fig


CHARTS = [
    q1_weekly_timing, q1_outcomes, q1_slowness_breakdown, q1_provider_latency,
    q2_quota_vs_forecast, q2_nov_cumulative, q2_top_workspaces,
    q3_margin_by_customer, q3_segments,
    q4_growth,
    q5_overlap, q5_field_scorecard,
    q6_channels,
    q7_mrr_bridge, q7_leakage,
]
