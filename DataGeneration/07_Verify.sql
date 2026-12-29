/* ============================================================
   07_Verify.sql
   Верифікація даних (розділ 2.4 завдання):
     A. кількість записів проти вимог завдання
     B. перевірки бізнес-логіки (кожна має дати 0 порушень)
     C. перерахунок рахунків за місяць за формулами usp_GenerateMonthlyInvoices
     D. розподіли для аналізу реалістичності
     E. тест швидкодії запиту на великих обсягах
     F. розміри таблиць
   Запускати ПІСЛЯ BULK_LOAD_FINISH.sql (щоб працювали індекси).
   Результати зручно використати як скриншоти для пояснювальної записки.
   ============================================================ */
USE CableTV_OLTP;
GO
SET NOCOUNT ON;

-- ================= A. Вимоги завдання (варіант 10) =================
SELECT Requirement, Actual, Result FROM (
    SELECT 1 AS Ord, N'Абоненти (мін. 100 000)' AS Requirement, COUNT(*) AS Actual,
           CASE WHEN COUNT(*) >= 100000 THEN N'OK' ELSE N'FAIL' END AS Result FROM dbo.Subscribers
    UNION ALL
    SELECT 2, N'Замовлення фільмів (мін. 1 000 000)', COUNT(*),
           CASE WHEN COUNT(*) >= 1000000 THEN N'OK' ELSE N'FAIL' END FROM dbo.MovieOrders
    UNION ALL
    SELECT 3, N'Рахунки (факт-таблиця, мін. 500 000)', COUNT(*),
           CASE WHEN COUNT(*) >= 500000 THEN N'OK' ELSE N'FAIL' END FROM dbo.Invoices
    UNION ALL
    SELECT 4, N'Платежі (факт-таблиця, мін. 500 000)', COUNT(*),
           CASE WHEN COUNT(*) >= 500000 THEN N'OK' ELSE N'FAIL' END FROM dbo.Payments
    UNION ALL
    SELECT 5, N'Підключення каналів (мін. 100 000)', COUNT(*),
           CASE WHEN COUNT(*) >= 100000 THEN N'OK' ELSE N'FAIL' END FROM dbo.SubscriberChannels
    UNION ALL
    SELECT 6, N'Історія: тривалість у місяцях (мін. 36)',
           DATEDIFF(MONTH, MIN(OrderDateTime), MAX(OrderDateTime)),
           CASE WHEN DATEDIFF(MONTH, MIN(OrderDateTime), MAX(OrderDateTime)) >= 36 THEN N'OK' ELSE N'FAIL' END FROM dbo.MovieOrders
) x ORDER BY Ord;

SELECT t.name AS TableName, SUM(p.rows) AS RowsCount
FROM sys.tables t
JOIN sys.partitions p ON p.object_id = t.object_id AND p.index_id IN (0, 1)
WHERE SCHEMA_NAME(t.schema_id) = N'dbo'
GROUP BY t.name
ORDER BY RowsCount DESC;

-- ================= B. Перевірки бізнес-логіки (очікується Violations = 0) =================
SELECT CheckName, Violations, CASE WHEN Violations = 0 THEN N'OK' ELSE N'FAIL' END AS Result FROM (
    SELECT N'Замовлення поза періодом дії договору' AS CheckName, COUNT(*) AS Violations
    FROM dbo.MovieOrders mo JOIN dbo.Subscribers s ON s.SubscriberID = mo.SubscriberID
    WHERE CAST(mo.OrderDateTime AS DATE) < s.ContractDate
       OR (s.TerminationDate IS NOT NULL AND CAST(mo.OrderDateTime AS DATE) > s.TerminationDate)
    UNION ALL
    SELECT N'Замовлення раніше, ніж фільм додано в каталог', COUNT(*)
    FROM dbo.MovieOrders mo JOIN dbo.Movies m ON m.MovieID = mo.MovieID
    WHERE CAST(mo.OrderDateTime AS DATE) < m.AddedDate
    UNION ALL
    SELECT N'PaidAmount не дорівнює сумі платежів', COUNT(*)
    FROM dbo.Invoices i
    LEFT JOIN (SELECT InvoiceID, SUM(Amount) AS S FROM dbo.Payments GROUP BY InvoiceID) p ON p.InvoiceID = i.InvoiceID
    WHERE i.PaidAmount <> ISNULL(p.S, 0)
    UNION ALL
    SELECT N'Статус рахунку не відповідає оплаті', COUNT(*)
    FROM dbo.Invoices
    WHERE (InvoiceStatus = 'Paid'          AND PaidAmount <  TotalAmount)
       OR (InvoiceStatus = 'Unpaid'        AND PaidAmount <> 0)
       OR (InvoiceStatus = 'PartiallyPaid' AND (PaidAmount <= 0 OR PaidAmount >= TotalAmount))
       OR (InvoiceStatus = 'Overdue'       AND PaidAmount >= TotalAmount)
       OR (InvoiceStatus <> 'Paid'         AND PaidAmount >= TotalAmount)
    UNION ALL
    SELECT N'Платіж раніше дати виставлення рахунку', COUNT(*)
    FROM dbo.Payments p JOIN dbo.Invoices i ON i.InvoiceID = p.InvoiceID
    WHERE CAST(p.PaymentDateTime AS DATE) < i.IssueDate
    UNION ALL
    SELECT N'Платіж належить іншому абоненту, ніж рахунок', COUNT(*)
    FROM dbo.Payments p JOIN dbo.Invoices i ON i.InvoiceID = p.InvoiceID
    WHERE p.SubscriberID <> i.SubscriberID
    UNION ALL
    SELECT N'Статус Disconnected не узгоджений з TerminationDate', COUNT(*)
    FROM dbo.Subscribers
    WHERE (AccountStatus = 'Disconnected' AND TerminationDate IS NULL)
       OR (AccountStatus <> 'Disconnected' AND TerminationDate IS NOT NULL)
    UNION ALL
    SELECT N'Активні канали у абонента, що розірвав договір', COUNT(*)
    FROM dbo.SubscriberChannels sc JOIN dbo.Subscribers s ON s.SubscriberID = sc.SubscriberID
    WHERE s.AccountStatus = 'Disconnected' AND sc.SubscriptionStatus = 'Active'
    UNION ALL
    SELECT N'Підключення поза періодом дії договору', COUNT(*)
    FROM dbo.SubscriberChannels sc JOIN dbo.Subscribers s ON s.SubscriberID = sc.SubscriberID
    WHERE sc.ConnectedDate < s.ContractDate
       OR (s.TerminationDate IS NOT NULL AND (sc.ConnectedDate > s.TerminationDate OR sc.DisconnectedDate > s.TerminationDate))
    UNION ALL
    SELECT N'Дублікати активних підключень одного каналу', COUNT(*)
    FROM (SELECT SubscriberID, ChannelID FROM dbo.SubscriberChannels
          WHERE SubscriptionStatus = 'Active' GROUP BY SubscriberID, ChannelID HAVING COUNT(*) > 1) d
    UNION ALL
    SELECT N'Рахунок за місяць до договору або після розірвання', COUNT(*)
    FROM dbo.Invoices i JOIN dbo.Subscribers s ON s.SubscriberID = i.SubscriberID
    WHERE DATEFROMPARTS(i.BillingYear, i.BillingMonth, 1) > EOMONTH(ISNULL(s.TerminationDate, '2099-12-31'))
       OR EOMONTH(DATEFROMPARTS(i.BillingYear, i.BillingMonth, 1)) < s.ContractDate
    UNION ALL
    SELECT N'Абоненти без жодного підключення каналу', COUNT(*)
    FROM dbo.Subscribers s
    WHERE NOT EXISTS (SELECT 1 FROM dbo.SubscriberChannels sc WHERE sc.SubscriberID = s.SubscriberID)
) c
ORDER BY CASE WHEN Violations = 0 THEN 1 ELSE 0 END, CheckName;

-- ================= C. Перерахунок рахунків за місяць (формули usp_GenerateMonthlyInvoices) =================
DECLARE @Y INT = 2026, @M INT = 11;
DECLARE @PeriodStart DATE = DATEFROMPARTS(@Y, @M, 1);
DECLARE @PeriodEnd   DATE = EOMONTH(@PeriodStart);

;WITH calc AS (
    SELECT s.SubscriberID,
           ISNULL(ch.ChannelsSum, 0.00) AS ChannelsAmount,
           ISNULL(mv.MoviesSum, 0.00)   AS MoviesAmount
    FROM dbo.Subscribers s
    OUTER APPLY (
        SELECT SUM(sc.AgreedMonthlyPrice) AS ChannelsSum
        FROM dbo.SubscriberChannels sc
        WHERE sc.SubscriberID = s.SubscriberID
          AND sc.ConnectedDate <= @PeriodEnd
          AND (sc.DisconnectedDate IS NULL OR sc.DisconnectedDate >= @PeriodStart)
    ) ch
    OUTER APPLY (
        SELECT SUM(mo.PriceCharged) AS MoviesSum
        FROM dbo.MovieOrders mo
        WHERE mo.SubscriberID = s.SubscriberID
          AND mo.OrderStatus = 'Completed'
          AND mo.OrderDateTime >= CAST(@PeriodStart AS DATETIME2(0))
          AND mo.OrderDateTime <  DATEADD(DAY, 1, CAST(@PeriodEnd AS DATETIME2(0)))
    ) mv
    WHERE s.ContractDate <= @PeriodEnd
      AND (s.TerminationDate IS NULL OR s.TerminationDate >= @PeriodStart)
      AND ISNULL(ch.ChannelsSum, 0) + ISNULL(mv.MoviesSum, 0) > 0
)
SELECT N'Перерахунок рахунків за ' + CAST(@Y AS NVARCHAR(4)) + N'-' + RIGHT(N'0' + CAST(@M AS NVARCHAR(2)), 2) AS CheckName,
       COUNT(*) AS Mismatches,
       CASE WHEN COUNT(*) = 0 THEN N'OK' ELSE N'FAIL' END AS Result
FROM calc c
FULL OUTER JOIN (SELECT * FROM dbo.Invoices WHERE BillingYear = @Y AND BillingMonth = @M) i
    ON i.SubscriberID = c.SubscriberID
WHERE c.SubscriberID IS NULL OR i.SubscriberID IS NULL
   OR c.ChannelsAmount <> i.ChannelsAmount OR c.MoviesAmount <> i.MoviesAmount;

-- ================= D. Розподіли =================
-- D1. Абонентська база: нові / відключені по роках
SELECT y.Yr AS [Year],
       (SELECT COUNT(*) FROM dbo.Subscribers WHERE YEAR(ContractDate) = y.Yr) AS NewSubscribers,
       (SELECT COUNT(*) FROM dbo.Subscribers WHERE YEAR(TerminationDate) = y.Yr) AS DisconnectedSubscribers,
       (SELECT COUNT(*) FROM dbo.Subscribers
        WHERE ContractDate <= DATEFROMPARTS(y.Yr, 12, 31)
          AND (TerminationDate IS NULL OR TerminationDate > DATEFROMPARTS(y.Yr, 12, 31))) AS BaseAtYearEnd
FROM (VALUES (2022), (2023), (2024), (2025), (2026)) y(Yr)
ORDER BY y.Yr;

-- D2. Замовлення фільмів по роках і статусах
SELECT YEAR(OrderDateTime) AS [Year],
       COUNT(*) AS Orders,
       SUM(CASE WHEN OrderStatus = 'Completed' THEN 1 ELSE 0 END) AS Completed,
       SUM(CASE WHEN OrderStatus = 'Cancelled' THEN 1 ELSE 0 END) AS Cancelled,
       SUM(CASE WHEN OrderStatus = 'Refunded'  THEN 1 ELSE 0 END) AS Refunded,
       SUM(CASE WHEN OrderStatus = 'Completed' THEN PriceCharged ELSE 0 END) AS Revenue
FROM dbo.MovieOrders GROUP BY YEAR(OrderDateTime) ORDER BY [Year];

-- D3. Сезонність: замовлення за місяцями року
SELECT MONTH(OrderDateTime) AS MonthNo, COUNT(*) AS Orders
FROM dbo.MovieOrders GROUP BY MONTH(OrderDateTime) ORDER BY MonthNo;

-- D4. Рахунки по роках: виставлено / сплачено / прострочено
SELECT BillingYear, COUNT(*) AS Invoices, SUM(TotalAmount) AS Billed, SUM(PaidAmount) AS Paid,
       CAST(100.0 * SUM(PaidAmount) / SUM(TotalAmount) AS DECIMAL(5,2)) AS PaidPercent,
       SUM(CASE WHEN InvoiceStatus = 'Overdue' THEN 1 ELSE 0 END) AS OverdueInvoices
FROM dbo.Invoices GROUP BY BillingYear ORDER BY BillingYear;

-- D5. Виручка за останні 12 місяців (канали + фільми)
SELECT TOP (12) BillingYear, BillingMonth, COUNT(*) AS Invoices,
       SUM(ChannelsAmount) AS Channels, SUM(MoviesAmount) AS Movies, SUM(TotalAmount) AS Total
FROM dbo.Invoices GROUP BY BillingYear, BillingMonth ORDER BY BillingYear DESC, BillingMonth DESC;

-- D6. Топ-10 фільмів за замовленнями
EXEC dbo.usp_GetMoviePopularityOLTP @StartDate = '2022-01-01', @EndDate = '2026-12-28', @TopN = 10;

-- D7. Споживча орієнтація: частка замовлень улюбленого жанру (контроль логіки генератора)
IF OBJECT_ID(N'gen.SubscriberProfile') IS NOT NULL
    SELECT CAST(100.0 * SUM(CASE WHEN m.GenreID = p.FavGenreID THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,2)) AS PercentOrdersInFavouriteGenre
    FROM dbo.MovieOrders mo
    JOIN dbo.Movies m ON m.MovieID = mo.MovieID
    JOIN gen.SubscriberProfile p ON p.SubscriberID = mo.SubscriberID;

-- D8. Боржники: абоненти із простроченими рахунками
SELECT COUNT(DISTINCT SubscriberID) AS SubscribersWithOverdue, SUM(TotalAmount - PaidAmount) AS TotalDebt
FROM dbo.Invoices WHERE InvoiceStatus = 'Overdue';

-- ================= E. Продуктивність на великих обсягах (OLTP) =================
PRINT N'--- Тест швидкодії: рейтинг фільмів за весь період (дивіться вкладку Messages) ---';
SET STATISTICS TIME ON;
SET STATISTICS IO ON;
EXEC dbo.usp_GetMoviePopularityOLTP @StartDate = '2022-01-01', @EndDate = '2026-12-28', @TopN = 20;
SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;

-- ================= F. Розмір даних =================
SELECT OBJECT_NAME(ps.object_id) AS TableName,
       SUM(CASE WHEN ps.index_id IN (0, 1) THEN ps.row_count ELSE 0 END) AS RowsCount,
       CAST(SUM(ps.reserved_page_count) * 8 / 1024.0 AS DECIMAL(12,1)) AS ReservedMB
FROM sys.dm_db_partition_stats ps
JOIN sys.tables t ON t.object_id = ps.object_id AND SCHEMA_NAME(t.schema_id) = N'dbo'
GROUP BY ps.object_id
ORDER BY ReservedMB DESC;