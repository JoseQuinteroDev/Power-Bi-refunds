# Shopify Returns Validation for Power BI

A data-engineering project that reconciles a Power BI sales dashboard's **returns / refunds** figures against the source of truth — **Shopify** — by sourcing returns directly from the **Shopify Admin GraphQL API** instead of recalculating them downstream in the BI model.

> Built for a Shopify-based apparel retailer. **All company names, identifiers, domains and figures in this repository are anonymized or illustrative.** Power BI `.pbix` files are intentionally excluded (they embed credentials and cached data).

---

## The problem

The dashboard used by the finance team computed product returns with its own downstream logic, and the numbers **did not match Shopify's own reports**. The objective: make the dashboard's returns equal Shopify's, by pulling them from the API as the single source.

The work is structured in two phases:

1. **Local validation** *(this repository)* — prove the API figure matches Shopify, month by month, before changing anything in production.
2. **Production** — feed the validated, API-sourced figure into the published dataset.

---

## Architecture

A **Power BI composite model**: a live connection to the published dataset (read-only) layered with **local tables sourced from the Shopify Admin GraphQL API** via Power Query.

```
Local PBIX (validation copy)
│
├── Live connection → published "Sales" dataset  (DirectQuery-to-Analysis-Services, read-only)
│     └── Orders, OrderItems, Calendar, productive measures
│
└── Local tables (Power Query → Shopify Admin GraphQL API)
      ├── Config             — OAuth token + shared parameters/window
      ├── Refunds            — 1 row per refund (header)
      ├── RefundLineItems    — 1 row per returned line (real per-line VAT)
      └── RefundTransactions — 1 row per cash movement (refund / change)
```

**Three grains on purpose:** refund header (cash), returned line items (merchandise + real VAT), and transactions (the only true source of cash movement). A shared `Calendar` lets every table slice by **refund date** (not original order date), which is how Shopify attributes returns.

---

## What this project demonstrates

**Power Query (M)**
- Cursor-based **GraphQL pagination** with `List.Generate`.
- **OAuth 2.0 `client_credentials`** token exchange, minted on every refresh (see *Challenges* below).
- **Throttle-resilient extraction**: detect rate-limited pages and retry with back-off.
- **Locale-aware parsing** (`Number.FromText(x, "en-US")`) to avoid the Spanish thousands/decimal trap.
- **Buffer-then-postfilter** windowing so late-arriving refunds aren't silently dropped.
- Defensive, **schema-forced** output tables that survive an empty API response.

**DAX**
- Validation measures, a gross-vs-net reconciliation, and a net-sales waterfall (`Net Sales = Gross − Discounts − Returns`).

**Power BI modeling**
- Composite model layering local API tables on a DirectQuery-to-AS live connection; relationships to a shared calendar.

**Shopify Admin API**
- GraphQL across orders, refunds, refund line items, transactions and shipping lines.
- Access scopes and **protected-customer-data tiers**, plus ShopifyQL / Analytics access requirements.

**Tooling**
- A PowerShell helper that queries the **live in-memory Power BI model** over ADOMD.NET to measure results without opening the report UI (`src/tools/`).

---

## Key challenges solved

1. **Authentication migration.** The platform retired legacy static custom-app tokens mid-project. The connection was rebuilt to mint a short-lived Admin API token via **OAuth `client_credentials`** on every refresh — robust and unattended.

2. **Gross vs. net — the core insight.** A refund line item's `subtotalSet` is the **list price (pre-discount)**, ~16% above what was actually refunded. The API matched Shopify's Returns report **to the cent** only when returns were measured **net** — `total_refunded − VAT − shipping` — not from the line subtotal. *Lesson: validate the definition, not just the number.*

3. **The 60-day order window.** By default the API only returns recent orders, silently dropping refunds on older orders → one month came up ~36% short. Resolved by requesting the `read_all_orders` scope (which required an app reinstall and protected-data approval — adding the scope to config alone wasn't enough).

4. **Throttling & pagination.** Once the window opened, the heavy nested query hit API rate limits. Added retry/back-off so pagination survives throttling, plus a refunded-orders-only filter to cut volume.

5. **Analytics access tiers.** Pulling Shopify's own `discounts` / `net_sales` aggregates requires the `read_reports` scope **and** Level-2 protected-customer-data access — the exact requirements are documented in `docs/methodology.md`.

---

## Repository layout

```
README.md
.gitignore
src/
  power-query/
    Config.pq            shared params + OAuth token exchange
    RefundLineItems.pq   paginated, throttle-resilient GraphQL extraction
  dax/
    measures.dax         returns + net-sales waterfall (validation)
  tools/
    run-dax.ps1          query the live Power BI model via ADOMD.NET
docs/
  methodology.md         approach, findings and lessons learned
```

---

## Notes

- `.pbix` binaries are excluded by design — they embed the OAuth client id/secret in parameters and cache model data.
- Identifiers, domains and monetary figures are illustrative.
- *README available in Spanish on request.*
