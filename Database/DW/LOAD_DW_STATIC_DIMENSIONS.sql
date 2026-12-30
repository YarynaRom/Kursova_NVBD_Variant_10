/* ============================================================
   LOAD_DW_STATIC_DIMENSIONS.sql
   Наповнення вимірів, які не залежать від OLTP-бази:
     - DimDate (2017-01-01 .. 2027-12-31), DimTime (24 години)
     - довідники статусів, способів оплати, типів подій
     - "невідомі" члени (ключ -1) для DimSubscriber, DimChannel, DimMovie
     - службова партія 0 та водяні знаки етл
   Скрипт можна запускати повторно: наявні рядки не дублюються.
   ============================================================ */
USE CableTV_DW;
GO
SET NOCOUNT ON;
GO

/* ---------- 0. Службова партія 0 (джерело сталих довідників) ---------- */
IF NOT EXISTS (SELECT 1 FROM audit.ETLBatch WHERE BatchID = 0)
BEGIN
    SET IDENTITY_INSERT audit.ETLBatch ON;
    INSERT INTO audit.ETLBatch (BatchID, BatchName, LoadType, StartTime, EndTime, Status, Message)
    VALUES (0, N'Початкове наповнення статичних довідників', 'Seed', SYSDATETIME(), SYSDATETIME(), 'Succeeded',
            N'DimDate, DimTime, довідники статусів, невідомі члени вимірів');
    SET IDENTITY_INSERT audit.ETLBatch OFF;
END
GO

/* ---------- 1. DimDate ---------- */
DECLARE @StartDate DATE = '2017-01-01';
DECLARE @EndDate   DATE = '2027-12-31';

;WITH n AS (
    SELECT TOP (DATEDIFF(DAY, @StartDate, @EndDate) + 1)
           ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS i
    FROM sys.all_objects AS a
    CROSS JOIN sys.all_objects AS b
),
d AS (
    SELECT DATEADD(DAY, i, @StartDate) AS FullDate FROM n
),
x AS (
    SELECT FullDate,
           YEAR(FullDate)  AS y,
           MONTH(FullDate) AS m,
           DAY(FullDate)   AS dd,
           (DATEDIFF(DAY, '19000101', FullDate) % 7) + 1 AS dow   -- 1900-01-01 - понеділок
    FROM d
)
INSERT INTO dbo.DimDate (DateKey, FullDate, CalendarYear, QuarterNumber, QuarterName,
                         MonthNumber, MonthName, YearMonthKey, YearMonthName, FirstDayOfMonthKey,
                         DayOfMonth, DayOfWeekNumber, DayName, IsoWeekNumber, IsWeekend, Season)
SELECT x.y * 10000 + x.m * 100 + x.dd,
       x.FullDate,
       x.y,
       (x.m - 1) / 3 + 1,
       CONCAT(CAST(x.y AS NVARCHAR(4)), N' Q', (x.m - 1) / 3 + 1),
       x.m,
       CHOOSE(x.m, N'Січень', N'Лютий', N'Березень', N'Квітень', N'Травень', N'Червень',
                   N'Липень', N'Серпень', N'Вересень', N'Жовтень', N'Листопад', N'Грудень'),
       x.y * 100 + x.m,
       CONCAT(CHOOSE(x.m, N'Січень', N'Лютий', N'Березень', N'Квітень', N'Травень', N'Червень',
                          N'Липень', N'Серпень', N'Вересень', N'Жовтень', N'Листопад', N'Грудень'),
              N' ', CAST(x.y AS NVARCHAR(4))),
       x.y * 10000 + x.m * 100 + 1,
       x.dd,
       x.dow,
       CHOOSE(x.dow, N'Понеділок', N'Вівторок', N'Середа', N'Четвер', N'П’ятниця', N'Субота', N'Неділя'),
       DATEPART(ISO_WEEK, x.FullDate),
       CASE WHEN x.dow >= 6 THEN 1 ELSE 0 END,
       CASE WHEN x.m IN (12, 1, 2) THEN N'Зима'
            WHEN x.m IN (3, 4, 5)  THEN N'Весна'
            WHEN x.m IN (6, 7, 8)  THEN N'Літо'
            ELSE N'Осінь' END
FROM x
WHERE NOT EXISTS (SELECT 1 FROM dbo.DimDate t
                  WHERE t.DateKey = x.y * 10000 + x.m * 100 + x.dd);
GO

/* ---------- 2. DimTime ---------- */
INSERT INTO dbo.DimTime (TimeKey, HourOfDay, HourLabel, DayPart, DayPartOrder)
SELECT h.h,
       h.h,
       CONCAT(RIGHT(CONCAT('0', h.h), 2), N':00-', RIGHT(CONCAT('0', h.h), 2), N':59'),
       CASE WHEN h.h BETWEEN 0  AND 5  THEN N'Ніч'
            WHEN h.h BETWEEN 6  AND 11 THEN N'Ранок'
            WHEN h.h BETWEEN 12 AND 17 THEN N'День'
            ELSE N'Вечір' END,
       CASE WHEN h.h BETWEEN 0  AND 5  THEN 1
            WHEN h.h BETWEEN 6  AND 11 THEN 2
            WHEN h.h BETWEEN 12 AND 17 THEN 3
            ELSE 4 END
FROM (SELECT TOP (24) CAST(ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS SMALLINT) AS h
      FROM sys.all_objects) AS h
WHERE NOT EXISTS (SELECT 1 FROM dbo.DimTime t WHERE t.TimeKey = h.h);
GO

/* ---------- 3. Статуси замовлень ---------- */
INSERT INTO dbo.DimOrderStatus (OrderStatusKey, OrderStatusCode, OrderStatusName, IsRevenue)
SELECT v.k, v.c, v.n, v.r
FROM (VALUES (-1, 'Unknown',   N'Невідомо',  0),
             ( 1, 'Completed', N'Виконано',  1),
             ( 2, 'Cancelled', N'Скасовано', 0),
             ( 3, 'Refunded',  N'Повернено', 0)) AS v(k, c, n, r)
WHERE NOT EXISTS (SELECT 1 FROM dbo.DimOrderStatus t WHERE t.OrderStatusKey = v.k);
GO

/* ---------- 4. Статуси рахунків ---------- */
INSERT INTO dbo.DimInvoiceStatus (InvoiceStatusKey, InvoiceStatusCode, InvoiceStatusName, IsSettled)
SELECT v.k, v.c, v.n, v.s
FROM (VALUES (-1, 'Unknown',       N'Невідомо',          0),
             ( 1, 'Unpaid',        N'Не сплачено',       0),
             ( 2, 'PartiallyPaid', N'Частково сплачено', 0),
             ( 3, 'Paid',          N'Сплачено',          1),
             ( 4, 'Overdue',       N'Прострочено',       0)) AS v(k, c, n, s)
WHERE NOT EXISTS (SELECT 1 FROM dbo.DimInvoiceStatus t WHERE t.InvoiceStatusKey = v.k);
GO

/* ---------- 5. Способи оплати ---------- */
INSERT INTO dbo.DimPaymentMethod (PaymentMethodKey, PaymentMethodCode, PaymentMethodName, MethodGroup)
SELECT v.k, v.c, v.n, v.g
FROM (VALUES (-1, 'Unknown',      N'Невідомо',                   N'Невідомо'),
             ( 1, 'Card',         N'Банківська картка',          N'Картки та гаманці'),
             ( 2, 'ApplePay',     N'Apple Pay',                  N'Картки та гаманці'),
             ( 3, 'GooglePay',    N'Google Pay',                 N'Картки та гаманці'),
             ( 4, 'BankTransfer', N'Банківський переказ',        N'Банківський переказ'),
             ( 5, 'Terminal',     N'Термінал самообслуговування', N'Термінали')) AS v(k, c, n, g)
WHERE NOT EXISTS (SELECT 1 FROM dbo.DimPaymentMethod t WHERE t.PaymentMethodKey = v.k);
GO

/* ---------- 6. Типи подій ---------- */
INSERT INTO dbo.DimEventType (EventTypeKey, EventTypeCode, EventTypeName, EventCategory, Direction)
SELECT v.k, v.c, v.n, v.g, v.d
FROM (VALUES (1, 'ChannelConnected',    N'Підключення каналу',   N'Канали',   1),
             (2, 'ChannelDisconnected', N'Відключення каналу',   N'Канали',  -1),
             (3, 'ContractSigned',      N'Укладення договору',   N'Абоненти', 1),
             (4, 'ContractTerminated',  N'Розірвання договору',  N'Абоненти',-1)) AS v(k, c, n, g, d)
WHERE NOT EXISTS (SELECT 1 FROM dbo.DimEventType t WHERE t.EventTypeKey = v.k);
GO

/* ---------- 7. "Невідомі" члени (ключ -1) ----------
   Якщо під час завантаження фактів Lookup не знайшов ключ, рядок не втрачається:
   він отримує ключ -1 і потрапляє у звіти як "Невідомо". */
IF NOT EXISTS (SELECT 1 FROM dbo.DimSubscriber WHERE SubscriberKey = -1)
BEGIN
    SET IDENTITY_INSERT dbo.DimSubscriber ON;
    INSERT INTO dbo.DimSubscriber
        (SubscriberKey, SubscriberID, AccountNumber, LastName, FirstName, MiddleName, FullName, BirthDate, AgeGroup,
         Phone, Email, City, District, StreetAddress, ContractDate, ContractYear, AccountStatus,
         ValidFrom, ValidTo, IsCurrent, VersionNo, RowHash, InsertBatchID)
    VALUES
        (-1, -1, 'UNKNOWN', N'Невідомо', N'Невідомо', NULL, N'Невідомий абонент', NULL, N'Невідомо',
         NULL, NULL, N'Невідомо', N'Невідомо', N'Невідомо', NULL, NULL, 'Unknown',
         '1900-01-01', '9999-12-31', 1, 1, CAST(0x00 AS BINARY(32)), 0);
    SET IDENTITY_INSERT dbo.DimSubscriber OFF;
END
GO

IF NOT EXISTS (SELECT 1 FROM dbo.DimChannel WHERE ChannelKey = -1)
BEGIN
    SET IDENTITY_INSERT dbo.DimChannel ON;
    INSERT INTO dbo.DimChannel
        (ChannelKey, ChannelID, ChannelName, ChannelNumber, Language, Resolution, MonthlyPrice, IsActive,
         GroupID, GroupName, GroupDescription, GroupBasePrice, RowHash, InsertBatchID)
    VALUES
        (-1, -1, N'Невідомо', 0, N'Невідомо', 'N/A', 0, 0,
         -1, N'Невідомо', NULL, 0, CAST(0x00 AS BINARY(32)), 0);
    SET IDENTITY_INSERT dbo.DimChannel OFF;
END
GO

IF NOT EXISTS (SELECT 1 FROM dbo.DimMovie WHERE MovieKey = -1)
BEGIN
    SET IDENTITY_INSERT dbo.DimMovie ON;
    INSERT INTO dbo.DimMovie
        (MovieKey, MovieID, Title, GenreID, GenreName, ReleaseYear, ReleaseDecade, DurationMinutes, DurationBand,
         Country, AgeRating, IMDbRating, RatingBand, RentalPrice, AddedDate, RowHash, InsertBatchID)
    VALUES
        (-1, -1, N'Невідомо', -1, N'Невідомо', 0, N'Невідомо', 0, N'Невідомо',
         N'Невідомо', 'N/A', 0.0, N'Невідомо', 0, '1900-01-01', CAST(0x00 AS BINARY(32)), 0);
    SET IDENTITY_INSERT dbo.DimMovie OFF;
END
GO

/* ---------- 8. Водяні знаки (початок = 0) ---------- */
INSERT INTO etl.Watermark (TableName, LastLoadedKey)
SELECT v.t, 0
FROM (VALUES ('FactMovieOrders'), ('FactInvoices'), ('FactPayments'),
             ('FactSubscriptionEvents'), ('FactSubscriberEvents')) AS v(t)
WHERE NOT EXISTS (SELECT 1 FROM etl.Watermark w WHERE w.TableName = v.t);
GO

/* ---------- Перевірка ---------- */
SELECT N'DimDate'          AS TableName, COUNT(*) AS RowsCount FROM dbo.DimDate
UNION ALL SELECT N'DimTime',          COUNT(*) FROM dbo.DimTime
UNION ALL SELECT N'DimOrderStatus',   COUNT(*) FROM dbo.DimOrderStatus
UNION ALL SELECT N'DimInvoiceStatus', COUNT(*) FROM dbo.DimInvoiceStatus
UNION ALL SELECT N'DimPaymentMethod', COUNT(*) FROM dbo.DimPaymentMethod
UNION ALL SELECT N'DimEventType',     COUNT(*) FROM dbo.DimEventType
UNION ALL SELECT N'DimSubscriber (unknown member)', COUNT(*) FROM dbo.DimSubscriber
UNION ALL SELECT N'DimChannel (unknown member)',    COUNT(*) FROM dbo.DimChannel
UNION ALL SELECT N'DimMovie (unknown member)',      COUNT(*) FROM dbo.DimMovie
UNION ALL SELECT N'etl.Watermark',    COUNT(*) FROM etl.Watermark;
GO