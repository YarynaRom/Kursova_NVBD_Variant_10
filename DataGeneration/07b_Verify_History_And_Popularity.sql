/* ============================================================
   07b_Verify_History_And_Popularity.sql
   Додаткова верифікація даних (етап 2.4) за зауваженнями викладача:
     A. Історія охоплює щонайменше 5 років (по кожній таблиці)
     B. Кількість записів по роках (усі п'ять років заповнені)
     C. Замовлення розподілені між фільмами нерівномірно
        (є популярні та малопопулярні)
     D. Групи фільмів за популярністю (дані для діаграми у записці)
   Запускати після 06, FINISH та 07 (допоміжна схема gen не потрібна).
   ============================================================ */
USE CableTV_OLTP;
GO
SET NOCOUNT ON;
GO

/* ===== A. Охоплення історії ===== */
PRINT N'--- A. Охоплення історії ---';
;WITH d AS (
    SELECT N'MovieOrders (дата замовлення)'    AS DataSet, CAST(OrderDateTime  AS DATE) AS Dt FROM dbo.MovieOrders
    UNION ALL
    SELECT N'Invoices (розрахунковий місяць)',             DATEFROMPARTS(BillingYear, BillingMonth, 1) FROM dbo.Invoices
    UNION ALL
    SELECT N'Payments (дата платежу)',                     CAST(PaymentDateTime AS DATE)  FROM dbo.Payments
    UNION ALL
    SELECT N'SubscriberChannels (дата підключення)',       ConnectedDate                  FROM dbo.SubscriberChannels
    UNION ALL
    SELECT N'Subscribers (дата договору)',                 ContractDate                   FROM dbo.Subscribers
)
SELECT DataSet,
       MIN(Dt)                                              AS FirstDate,
       MAX(Dt)                                              AS LastDate,
       DATEDIFF(DAY, MIN(Dt), MAX(Dt)) + 1                  AS DaysCovered,
       CAST((DATEDIFF(DAY, MIN(Dt), MAX(Dt)) + 1) / 365.25 AS DECIMAL(5,2)) AS YearsCovered,
       COUNT(DISTINCT YEAR(Dt))                             AS CalendarYears,
       COUNT(DISTINCT YEAR(Dt) * 100 + MONTH(Dt))           AS MonthsWithData
FROM d
GROUP BY DataSet
ORDER BY DataSet;
GO

/* ===== B. Записи по роках ===== */
PRINT N'--- B. Записи по роках ---';
;WITH o AS (SELECT YEAR(OrderDateTime)   AS Y, COUNT(*) AS Cnt FROM dbo.MovieOrders GROUP BY YEAR(OrderDateTime)),
      i AS (SELECT YEAR(IssueDate)       AS Y, COUNT(*) AS Cnt FROM dbo.Invoices    GROUP BY YEAR(IssueDate)),
      p AS (SELECT YEAR(PaymentDateTime) AS Y, COUNT(*) AS Cnt FROM dbo.Payments    GROUP BY YEAR(PaymentDateTime)),
      s AS (SELECT YEAR(ContractDate)    AS Y, COUNT(*) AS Cnt FROM dbo.Subscribers GROUP BY YEAR(ContractDate)),
      y AS (SELECT Y FROM o UNION SELECT Y FROM i UNION SELECT Y FROM p UNION SELECT Y FROM s)
SELECT y.Y                       AS [Year],
       ISNULL(s.Cnt, 0)          AS NewSubscribers,
       ISNULL(o.Cnt, 0)          AS MovieOrders,
       ISNULL(i.Cnt, 0)          AS InvoicesIssued,
       ISNULL(p.Cnt, 0)          AS Payments
FROM y
LEFT JOIN s ON s.Y = y.Y
LEFT JOIN o ON o.Y = y.Y
LEFT JOIN i ON i.Y = y.Y
LEFT JOIN p ON p.Y = y.Y
ORDER BY y.Y;
GO

/* ===== C. Нерівномірність розподілу замовлень між фільмами ===== */
PRINT N'--- C. Розподіл замовлень між фільмами ---';
;WITH m AS (
    SELECT mv.MovieID, COUNT(o.OrderID) AS Orders
    FROM dbo.Movies AS mv
    LEFT JOIN dbo.MovieOrders AS o ON o.MovieID = mv.MovieID
    GROUP BY mv.MovieID
),
r AS (
    SELECT Orders,
           ROW_NUMBER() OVER (ORDER BY Orders DESC, MovieID) AS Rnk,
           COUNT(*) OVER ()                                   AS N,
           SUM(CAST(Orders AS BIGINT)) OVER ()                AS Total
    FROM m
),
med AS (
    SELECT DISTINCT PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY Orders) OVER () AS MedianOrders FROM m
)
SELECT MAX(r.N)                                             AS Movies,
       MAX(r.Total)                                         AS TotalOrders,
       MAX(r.Orders)                                        AS MaxOrdersPerMovie,
       MIN(r.Orders)                                        AS MinOrdersPerMovie,
       CAST(AVG(CAST(r.Orders AS FLOAT)) AS DECIMAL(10,1))  AS AvgOrdersPerMovie,
       MAX(med.MedianOrders)                                AS MedianOrdersPerMovie,
       CAST(100.0 * SUM(CASE WHEN r.Rnk <= r.N * 0.01 THEN r.Orders ELSE 0 END) / MAX(r.Total) AS DECIMAL(5,1)) AS Top1PctMoviesShare,
       CAST(100.0 * SUM(CASE WHEN r.Rnk <= r.N * 0.10 THEN r.Orders ELSE 0 END) / MAX(r.Total) AS DECIMAL(5,1)) AS Top10PctMoviesShare,
       CAST(100.0 * SUM(CASE WHEN r.Rnk <= r.N * 0.20 THEN r.Orders ELSE 0 END) / MAX(r.Total) AS DECIMAL(5,1)) AS Top20PctMoviesShare,
       CAST(100.0 * SUM(CASE WHEN r.Rnk >  r.N * 0.50 THEN r.Orders ELSE 0 END) / MAX(r.Total) AS DECIMAL(5,1)) AS Bottom50PctMoviesShare
FROM r
CROSS JOIN med;
GO

/* ===== D. Групи фільмів за популярністю ===== */
PRINT N'--- D. Групи фільмів за популярністю ---';
;WITH m AS (
    SELECT mv.MovieID, COUNT(o.OrderID) AS Orders
    FROM dbo.Movies AS mv
    LEFT JOIN dbo.MovieOrders AS o ON o.MovieID = mv.MovieID
    GROUP BY mv.MovieID
),
b AS (
    SELECT Orders,
           CASE WHEN Orders = 0    THEN 1
                WHEN Orders < 50   THEN 2
                WHEN Orders < 200  THEN 3
                WHEN Orders < 1000 THEN 4
                WHEN Orders < 5000 THEN 5
                ELSE 6 END AS BucketNo,
           CASE WHEN Orders = 0    THEN N'0 замовлень'
                WHEN Orders < 50   THEN N'1-49 (малопопулярні)'
                WHEN Orders < 200  THEN N'50-199'
                WHEN Orders < 1000 THEN N'200-999'
                WHEN Orders < 5000 THEN N'1000-4999 (популярні)'
                ELSE N'5000+ (хіти)' END AS Bucket
    FROM m
)
SELECT Bucket,
       COUNT(*)                                                                    AS Movies,
       CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS DECIMAL(5,1))              AS PctOfMovies,
       SUM(CAST(Orders AS BIGINT))                                                 AS OrdersInBucket,
       CAST(100.0 * SUM(CAST(Orders AS BIGINT)) / SUM(SUM(CAST(Orders AS BIGINT))) OVER () AS DECIMAL(5,1)) AS PctOfOrders
FROM b
GROUP BY BucketNo, Bucket
ORDER BY BucketNo;
GO