// =============================================================================
//  Config — shared parameters + OAuth access token (minted on every refresh)
// -----------------------------------------------------------------------------
//  Every other query references this one as its single source of headers,
//  GraphQL URL and reporting window — the token and domain are never inlined
//  in individual queries.
//
//  Expected Power BI parameters (Modeling → Manage parameters):
//    ShopifyStoreUrl      e.g. your-store.myshopify.com
//    ShopifyApiVersion    e.g. 2026-01
//    ShopifyClientId      app API key            (kept out of source control)
//    ShopifyClientSecret  app API secret         (kept out of source control)
//    FechaInicio / FechaFin   reporting window (Date)
//
//  Temporal filter is by refund.createdAt / transaction.processedAt — NOT by
//  the original order date.
// =============================================================================
let
    BufferDays = 21,

    // Accept "domain", "https://domain" or "https://domain/"
    StripScheme = (u as text) as text =>
        let
            s1 = Text.Replace(Text.Replace(u, "https://", ""), "http://", ""),
            s2 = if Text.EndsWith(s1, "/") then Text.Start(s1, Text.Length(s1) - 1) else s1
        in
            s2,
    ShopDomain = StripScheme(ShopifyStoreUrl),

    // --- OAuth 2.0 client_credentials -------------------------------------
    // Exchange the app's client id/secret for a short-lived (~24h) Admin API
    // token on every refresh. This replaced retired static custom-app tokens.
    TokenResponse = Json.Document(Web.Contents(
        "https://" & ShopDomain,
        [
            RelativePath = "admin/oauth/access_token",
            Headers      = [ #"Content-Type" = "application/x-www-form-urlencoded" ],
            Content      = Text.ToBinary(
                "grant_type=client_credentials"
                & "&client_id=" & ShopifyClientId
                & "&client_secret=" & ShopifyClientSecret )
        ]
    )),
    AccessToken = TokenResponse[access_token],

    // --- Reporting window --------------------------------------------------
    // Query the API with a ±21-day buffer (by updated_at) to catch late refunds,
    // then each table post-filters at row level by refund/transaction date.
    StartBuffer = Date.AddDays(FechaInicio, -BufferDays),
    EndBuffer   = Date.AddDays(FechaFin,     BufferDays),
    OrdersQuery =
        "updated_at:>=" & Date.ToText(StartBuffer, "yyyy-MM-dd")
        & " AND updated_at:<=" & Date.ToText(EndBuffer, "yyyy-MM-dd")
        & " AND -test:true"
        // Only orders that actually carry a refund — keeps the page count (and
        // therefore the API throttle pressure) low.
        & " AND (financial_status:refunded OR financial_status:partially_refunded)",

    StartDT = #datetime(Date.Year(FechaInicio), Date.Month(FechaInicio), Date.Day(FechaInicio), 0, 0, 0),
    EndDT   = #datetime(Date.Year(FechaFin),    Date.Month(FechaFin),    Date.Day(FechaFin),   23, 59, 59),

    Config = [
        ShopDomain  = ShopDomain,
        ApiVersion  = ShopifyApiVersion,
        AccessToken = AccessToken,
        StartDT     = StartDT,
        EndDT       = EndDT,
        OrdersQuery = OrdersQuery,
        GraphQLUrl  = "https://" & ShopDomain & "/admin/api/" & ShopifyApiVersion & "/graphql.json",
        Headers     = [ #"Content-Type" = "application/json", #"X-Shopify-Access-Token" = AccessToken ]
    ]
in
    Config
