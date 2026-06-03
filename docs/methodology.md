# Methodology & lessons learned

> Anonymized write-up of how the returns figure was validated against Shopify, and the non-obvious findings along the way.

## Objective

A Power BI sales dashboard computed product **returns** with downstream logic that disagreed with **Shopify's own reports**. The goal was to source returns straight from the **Shopify Admin GraphQL API** and prove — month by month — that the API figure matches Shopify before changing production.

## Approach

1. **Work on a copy, never production.** A validation copy of the report was used; the published dataset and its productive `Returns` measure were never modified (they are the comparison baseline).
2. **Composite model.** Keep the live connection to the published dataset (gross sales, discounts, calendar) and *add* local tables that call the Shopify API. This lets the API figures sit side-by-side with the productive ones in the same model.
3. **Right grain, right date.** Returns are pulled at three grains (refund header, returned line item, transaction) and attributed by **refund date**, which is how Shopify's Returns report counts them — not by original order date.
4. **Triangulate.** Compare API vs the manual Shopify checkpoint vs the productive measure, and chase every gap to a root cause instead of fudging numbers.

## Findings (the non-obvious ones)

### 1. Returns must be measured NET, not from the line "subtotal"
The refund line item's `subtotalSet` is the **list price (pre-discount)**. Summing it overstated returns by ~16% (the embedded discount). The API only matched Shopify's Returns report **to the cent** when returns were computed as **actual cash refunded − VAT − shipping**. Validating one clean month this way produced a match within rounding.

*Takeaway: validate the **definition** of a metric, not just its magnitude.*

### 2. The 60-day order window
By default the Admin API only returns recent orders, so refunds on **older** orders are silently missing — one month came up ~36% short, and the shortfall *grew by a day each day* (a tell-tale sign of a rolling window, not a calculation bug). Granting the `read_all_orders` scope fixed it, but the scope had to be **requested + the app reinstalled** (adding it to config alone did nothing) and it depends on protected-customer-data access.

### 3. Discounts vs returns are separate lines — and that's deliberate
For a net-sales waterfall `Net = Gross − Discounts − Returns`, the discount on a returned item lives in the **Discounts** line (recorded at sale), and **Returns** reverses only the **net** cash. Valuing returns at list price would subtract the discount twice. This keeps the two cleanly separate without double-counting.

### 4. API throttling on heavy nested queries
Once the order window opened up, the nested refund-line-item query hit rate limits. Two mitigations: a **retry/back-off** on throttled pages (a throttled GraphQL response arrives with no `data`), and a `financial_status` filter so only refunded orders are paged — cutting volume by an order of magnitude.

### 5. Shopify Analytics is a different access tier
Shopify's own aggregates (`discounts`, `shipping_charges`, `net_sales`) come from a ShopifyQL/Analytics surface that an app token reaches via the `shopifyqlQuery` field — which additionally requires the **`read_reports`** scope **and Level-2 protected-customer-data access**. Raw order fields (`totalDiscountsSet`, `totalShippingPriceSet`) are *gross* and don't match Analytics (which nets returns/cancellations), so they're not a drop-in substitute.

## Operational notes
- Locale matters: amounts are parsed with `Number.FromText(x, "en-US")` because the workstation locale reads `.` as a thousands separator.
- The credentials live only in Power BI parameters and a local secrets file — never in source control (see `.gitignore`).
- The live model can be queried from the terminal over ADOMD.NET (`src/tools/run-dax.ps1`), which made measure validation fast and scriptable.
