// =============================================================================
//  RefundLineItems — one row per returned line item, across all refunds in the
//  reporting window. Carries real per-line VAT (totalTaxSet).
// -----------------------------------------------------------------------------
//  Demonstrates:
//   • cursor-based GraphQL pagination (List.Generate)
//   • throttle-resilient fetch: a rate-limited page comes back without "data",
//     so wait and retry with back-off instead of crashing
//   • forced output schema, so an empty API response still yields a typed table
//   • net merchandise = subtotal_gross − tax  (the line "subtotal" is the LIST
//     price, pre-discount; the validated returns figure uses the NET amount)
// =============================================================================
let
    Cfg      = Config,
    Endpoint = "https://" & Cfg[ShopDomain],
    RelPath  = "admin/api/" & Cfg[ApiVersion] & "/graphql.json",

    FetchPage = (cursor as nullable text) as record =>
        let
            Query =
                "query($cursor: String, $q: String) {" &
                "  orders(first: 25, after: $cursor, query: $q, sortKey: UPDATED_AT) {" &
                "    pageInfo { hasNextPage endCursor }" &
                "    edges { node { id name refunds { id createdAt" &
                "      refundLineItems(first: 50) { edges { node {" &
                "        lineItem { id } quantity restockType" &
                "        subtotalSet { shopMoney { amount } } totalTaxSet { shopMoney { amount } }" &
                "      } } } } } }" &
                "  }" &
                "}",
            Body = Json.FromValue([ query = Query, variables = [ cursor = cursor, q = Cfg[OrdersQuery] ] ]),

            // Retry up to 8 times with a 3s back-off when the API throttles
            // (a throttled GraphQL response has no top-level "data" field).
            Attempt = (n as number) as record =>
                let
                    Resp = Json.Document(Web.Contents(Endpoint, [
                        RelativePath         = RelPath,
                        Content              = Body,
                        Headers              = Cfg[Headers],
                        ManualStatusHandling = {429, 500, 502, 503}
                    ]))
                in
                    if Record.HasFields(Resp, "data") and Resp[data] <> null then
                        Resp[data][orders]
                    else if n >= 8 then
                        error "GraphQL returned no data after 8 retries (throttled?)"
                    else
                        Function.InvokeAfter(() => @Attempt(n + 1), #duration(0, 0, 0, 3))
        in
            Attempt(0),

    Pages = List.Generate(
        () => [ cursor = null, page = FetchPage(null) ],
        each [page] <> null,
        each if [page][pageInfo][hasNextPage]
             then [ cursor = [page][pageInfo][endCursor], page = FetchPage([page][pageInfo][endCursor]) ]
             else [ cursor = null, page = null ],
        each [page] ),

    Edges = List.Combine(List.Transform(List.Select(Pages, each _ <> null), each _[edges])),

    Rows = List.Combine(List.Transform(Edges, (e) =>
        let o = e[node] in
            List.Combine(List.Transform(o[refunds], (r) =>
                List.Transform(r[refundLineItems][edges], (li) => [
                    refund_id        = r[id],
                    refund_createdAt = try DateTime.FromText(r[createdAt]) otherwise null,
                    order_id         = o[id],
                    order_name       = o[name],
                    line_item_id     = li[node][lineItem][id],
                    quantity         = li[node][quantity],
                    restock_type     = li[node][restockType],
                    subtotal_gross   = try Number.FromText(li[node][subtotalSet][shopMoney][amount], "en-US") otherwise 0,
                    tax_amount       = try Number.FromText(li[node][totalTaxSet][shopMoney][amount], "en-US") otherwise 0
                ]) )) )),

    // Forced schema => an empty result set still produces a well-typed table.
    Typed = Table.FromRecords(
        Rows,
        type table [
            refund_id        = text,
            refund_createdAt = nullable datetime,
            order_id         = text,
            order_name       = text,
            line_item_id     = nullable text,
            quantity         = nullable number,
            restock_type     = nullable text,
            subtotal_gross   = nullable number,
            tax_amount       = nullable number
        ],
        MissingField.UseNull
    ),

    WithNet  = Table.AddColumn(Typed, "subtotal_net", each [subtotal_gross] - [tax_amount], type number),
    InWindow = Table.SelectRows(WithNet, each
        [refund_createdAt] <> null
        and [refund_createdAt] >= Cfg[StartDT]
        and [refund_createdAt] <= Cfg[EndDT])
in
    InWindow
