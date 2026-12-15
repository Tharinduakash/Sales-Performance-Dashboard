let
    FilePath = "C:\BI_Project\online_retail_II.csv",

    // Load the raw CSV (1,067,371 rows, 8 columns)
    Source = Csv.Document(
        File.Contents(FilePath),
        [Delimiter = ",", Columns = 8, Encoding = 65001, QuoteStyle = QuoteStyle.Csv]
    ),
    PromotedHeaders = Table.PromoteHeaders(Source, [PromoteAllScalars = true]),

    // STEP 1 - Fix data types (en-US culture so "6.95" and dates parse correctly)
    ChangedTypes = Table.TransformColumnTypes(
        PromotedHeaders,
        {
            {"Invoice", type text}, {"StockCode", type text}, {"Description", type text},
            {"Quantity", Int64.Type}, {"InvoiceDate", type datetime}, {"Price", type number},
            {"Customer ID", type number}, {"Country", type text}
        },
        "en-US"
    ),

    // STEP 2 - Remove exact duplicate rows (34,335 rows removed)
    RemovedDuplicates = Table.Distinct(ChangedTypes),

    // STEP 3 - Remove non-product lines: postage, fees, manual adjustments, tests, gift vouchers (5,818 rows)
    NonProductCodes = {"POST", "DOT", "M", "C2", "D", "S", "B", "BANK CHARGES", "ADJUST",
                       "ADJUST2", "AMAZONFEE", "PADS", "CRUK", "TEST001", "TEST002"},
    RemovedNonProduct = Table.SelectRows(
        RemovedDuplicates,
        each not List.Contains(NonProductCodes, Text.Upper(Text.Trim([StockCode])))
             and not Text.StartsWith(Text.Upper([StockCode]), "GIFT_0001")
    ),

    // STEP 4 - Remove rows with zero or negative unit price (5,964 rows; also removes the blank descriptions)
    RemovedZeroPrice = Table.SelectRows(RemovedNonProduct, each [Price] > 0),

    // STEP 5 - Handle missing Customer ID: replace null with "Guest" (227,089 rows kept, not deleted)
    AddedCustomerID = Table.AddColumn(
        RemovedZeroPrice, "CustomerID",
        each if [Customer ID] = null then "Guest" else Text.From(Number.RoundDown([Customer ID])),
        type text
    ),
    AddedCustomerType = Table.AddColumn(
        AddedCustomerID, "CustomerType",
        each if [CustomerID] = "Guest" then "Guest" else "Registered",
        type text
    ),
    RemovedOldCustomerID = Table.RemoveColumns(AddedCustomerType, {"Customer ID"}),

    // STEP 6 - Clean text: trim spaces, remove hidden characters, upper-case descriptions
    CleanedText = Table.TransformColumns(
        RemovedOldCustomerID,
        {
            {"Description", each Text.Upper(Text.Trim(Text.Clean(_))), type text},
            {"Country", each Text.Trim(_), type text},
            {"StockCode", each Text.Upper(Text.Trim(_)), type text}
        }
    ),

    // STEP 7 - Standardise country names so the map / slicers read correctly
    CountryMap = [EIRE = "Ireland", RSA = "South Africa", USA = "United States"],
    StandardisedCountry = Table.TransformColumns(
        CleanedText,
        {{"Country", each Record.FieldOrDefault(CountryMap, _, _), type text}}
    ),

    // STEP 8 - Flag cancellations (invoice numbers starting with "C"; 17,914 rows)
    AddedTransactionType = Table.AddColumn(
        StandardisedCountry, "TransactionType",
        each if Text.StartsWith([Invoice], "C") then "Cancelled" else "Sale",
        type text
    ),

    // STEP 9 - Add Revenue column (negative for cancellations)
    AddedRevenue = Table.AddColumn(AddedTransactionType, "Revenue", each [Quantity] * [Price], type number),

    // STEP 10 - Split InvoiceDate into OrderDate (for the Date table) and OrderHour
    AddedOrderDate = Table.AddColumn(AddedRevenue, "OrderDate", each DateTime.Date([InvoiceDate]), type date),
    AddedOrderHour = Table.AddColumn(AddedOrderDate, "OrderHour", each Time.Hour([InvoiceDate]), Int64.Type),

    // STEP 11 - Group countries into regions for the Region slicer
    EuropeList = {"Ireland", "Germany", "France", "Netherlands", "Spain", "Switzerland", "Belgium",
                  "Portugal", "Channel Islands", "Italy", "Norway", "Sweden", "Cyprus", "Finland",
                  "Austria", "Denmark", "Greece", "Poland", "Malta", "Iceland", "Lithuania",
                  "European Community", "Czech Republic"},
    AddedRegion = Table.AddColumn(
        AddedOrderHour, "Region",
        each if [Country] = "United Kingdom" then "United Kingdom"
             else if List.Contains(EuropeList, [Country]) then "Europe (non-UK)"
             else "Rest of World",
        type text
    ),

    // Final column order (1,021,254 rows)
    ReorderedColumns = Table.ReorderColumns(
        AddedRegion,
        {"Invoice", "TransactionType", "InvoiceDate", "OrderDate", "OrderHour", "StockCode",
         "Description", "Quantity", "Price", "Revenue", "CustomerID", "CustomerType",
         "Country", "Region"}
    )
in
    ReorderedColumns
