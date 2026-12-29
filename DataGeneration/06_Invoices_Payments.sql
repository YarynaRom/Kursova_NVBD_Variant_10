/* ============================================================
   06_Invoices_Payments.sql
   Рахунки за січень 2022 - листопад 2026 (59 місяців) та платежі.
   Рахунок за грудень 2026 виставляється 01.01.2027 - це майбутнє, тому його немає.

   Суми рахунків рахуються за тими самими правилами, що й usp_GenerateMonthlyInvoices
   (повна місячна ціна за кожен канал, що діяв у місяці хоча б один день + сума
   замовлених фільмів зі статусом Completed), але одним запитом на всі місяці -
   це у десятки разів швидше, ніж 59 викликів процедури.
   07_Verify.sql перераховує один місяць за формулами процедури й порівнює з рахунками.

   Платіжна поведінка (gen.SubscriberProfile.PayBehavior):
     1 - платить вчасно: 92% повністю, 5% двома частинами, 2% частково, 1% не платить
     2 - платить із запізненням (на 16-45 день): 70% / 15% / 8% / 7%
     3 - боржник: 35% повністю (5-60 день), 15% двома частинами, 25% частково, 25% не платить
   Платежі після 28.12.2026 не створюються (дата кінця даних).
   Статуси: Paid / PartiallyPaid / Unpaid; прострочені (DueDate < 29.12.2026) -> Overdue.
   Запускати після 05_MovieOrders.sql
   ============================================================ */
USE CableTV_OLTP;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF EXISTS (SELECT 1 FROM sys.triggers WHERE parent_class = 1 AND is_disabled = 0)
    THROW 51050, N'Тригери ввімкнені. Спочатку виконайте BULK_LOAD_PREPARE.sql (інакше тригер платежів двічі додасть суми до PaidAmount).', 1;
IF OBJECT_ID(N'gen.SubscriberProfile') IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.MovieOrders) OR NOT EXISTS (SELECT 1 FROM dbo.SubscriberChannels)
    THROW 51051, N'Спочатку виконайте скрипти 01-05.', 1;
IF EXISTS (SELECT 1 FROM dbo.Invoices) OR EXISTS (SELECT 1 FROM dbo.Payments)
    THROW 51052, N'Таблиці Invoices/Payments уже заповнені. Для повторного запуску виконайте 00_ResetData.sql.', 1;

DECLARE @LastBillingMonth DATE         = '2026-11-01';
DECLARE @AsOf             DATE         = '2026-12-29';           -- "сьогодні" для визначення прострочення
DECLARE @Horizon          DATETIME2(0) = '2026-12-28 23:59:59';  -- кінець даних

-- ---------- 1. Розрахункові місяці ----------
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Місяці та суми за канали...';

SELECT t.BillingYear, t.BillingMonth, t.PeriodStart, t.PeriodEnd,
       DATEADD(DAY, 1,  t.PeriodEnd) AS IssueDate,
       DATEADD(DAY, 16, t.PeriodEnd) AS DueDate         -- IssueDate + 15 днів, як у процедурі
INTO #Months
FROM (
    SELECT y.Y AS BillingYear, m.M AS BillingMonth,
           DATEFROMPARTS(y.Y, m.M, 1)          AS PeriodStart,
           EOMONTH(DATEFROMPARTS(y.Y, m.M, 1)) AS PeriodEnd
    FROM (VALUES (2022), (2023), (2024), (2025), (2026)) y(Y)
    CROSS JOIN (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10),(11),(12)) m(M)
) t
WHERE t.PeriodStart <= @LastBillingMonth;
CREATE UNIQUE CLUSTERED INDEX IX_Months ON #Months (BillingYear, BillingMonth);

-- Канали: сума цін усіх підключень, що діяли хоча б день у місяці
SELECT sc.SubscriberID, m.BillingYear, m.BillingMonth, SUM(sc.AgreedMonthlyPrice) AS ChannelsAmount
INTO #Ch
FROM dbo.SubscriberChannels sc
JOIN #Months m ON sc.ConnectedDate <= m.PeriodEnd
              AND (sc.DisconnectedDate IS NULL OR sc.DisconnectedDate >= m.PeriodStart)
GROUP BY sc.SubscriberID, m.BillingYear, m.BillingMonth;

PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Суми за фільми...';

-- Фільми: замовлення зі статусом Completed у розрахунковому місяці
SELECT mo.SubscriberID, YEAR(mo.OrderDateTime) AS BillingYear, MONTH(mo.OrderDateTime) AS BillingMonth,
       SUM(mo.PriceCharged) AS MoviesAmount
INTO #Mv
FROM dbo.MovieOrders mo
WHERE mo.OrderStatus = 'Completed'
  AND mo.OrderDateTime < DATEADD(DAY, 1, CAST(EOMONTH(@LastBillingMonth) AS DATETIME2(0)))
GROUP BY mo.SubscriberID, YEAR(mo.OrderDateTime), MONTH(mo.OrderDateTime);

-- Об'єднання каналів і фільмів
SELECT ISNULL(c.SubscriberID, v.SubscriberID) AS SubscriberID,
       ISNULL(c.BillingYear,  v.BillingYear)  AS BillingYear,
       ISNULL(c.BillingMonth, v.BillingMonth) AS BillingMonth,
       ISNULL(c.ChannelsAmount, 0) AS ChannelsAmount,
       ISNULL(v.MoviesAmount,   0) AS MoviesAmount
INTO #Base
FROM #Ch c
FULL OUTER JOIN #Mv v
    ON v.SubscriberID = c.SubscriberID AND v.BillingYear = c.BillingYear AND v.BillingMonth = c.BillingMonth;

DROP TABLE #Ch;
DROP TABLE #Mv;

-- ---------- 2. Рахунки + випадкові числа ----------
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Формування рахунків...';

SELECT b.SubscriberID, b.BillingYear, b.BillingMonth, mo.IssueDate, mo.DueDate,
       CAST(b.ChannelsAmount AS DECIMAL(10,2)) AS ChannelsAmount,
       CAST(b.MoviesAmount   AS DECIMAL(10,2)) AS MoviesAmount,
       p.PayBehavior,
       (CHECKSUM(NEWID()) & 2147483647) AS r1, (CHECKSUM(NEWID()) & 2147483647) AS r2,
       (CHECKSUM(NEWID()) & 2147483647) AS r3, (CHECKSUM(NEWID()) & 2147483647) AS r4,
       (CHECKSUM(NEWID()) & 2147483647) AS r5, (CHECKSUM(NEWID()) & 2147483647) AS r6,
       (CHECKSUM(NEWID()) & 2147483647) AS r7, (CHECKSUM(NEWID()) & 2147483647) AS r8
INTO #Inv
FROM #Base b
JOIN #Months mo ON mo.BillingYear = b.BillingYear AND mo.BillingMonth = b.BillingMonth
JOIN dbo.Subscribers s ON s.SubscriberID = b.SubscriberID
JOIN gen.SubscriberProfile p ON p.SubscriberID = b.SubscriberID
WHERE s.ContractDate <= mo.PeriodEnd
  AND (s.TerminationDate IS NULL OR s.TerminationDate >= mo.PeriodStart)
  AND b.ChannelsAmount + b.MoviesAmount > 0;

DROP TABLE #Base;

-- ---------- 3. План платежів для кожного рахунку ----------
-- PlanType: 1 - повна оплата, 2 - дві частини, 3 - часткова оплата, 4 - не платить
SELECT ROW_NUMBER() OVER (ORDER BY i.BillingYear, i.BillingMonth, i.SubscriberID) AS InvoiceID,
       i.SubscriberID, i.BillingYear, i.BillingMonth, i.IssueDate, i.DueDate,
       i.ChannelsAmount, i.MoviesAmount, a.Total,
       e.PlanType, e.Pay1,
       CASE WHEN e.PlanType = 2 THEN a.Total - e.Pay1 ELSE CAST(0 AS DECIMAL(11,2)) END AS Pay2,
       t1.Pay1DT, t2.Pay2DT,
       v.Valid1, v.Valid2,
       i.r7, i.r8
INTO #Plan
FROM #Inv i
CROSS APPLY (SELECT i.ChannelsAmount + i.MoviesAmount AS Total, i.r1 % 100 AS P) a
CROSS APPLY (
    SELECT CASE i.PayBehavior
             WHEN 1 THEN CASE WHEN a.P < 92 THEN 1 WHEN a.P < 97 THEN 2 WHEN a.P < 99 THEN 3 ELSE 4 END
             WHEN 2 THEN CASE WHEN a.P < 70 THEN 1 WHEN a.P < 85 THEN 2 WHEN a.P < 93 THEN 3 ELSE 4 END
             ELSE        CASE WHEN a.P < 35 THEN 1 WHEN a.P < 50 THEN 2 WHEN a.P < 75 THEN 3 ELSE 4 END
           END AS PlanType0
) b
CROSS APPLY (
    SELECT CASE i.PayBehavior WHEN 1 THEN i.r2 % 15
                              WHEN 2 THEN 16 + i.r2 % 30
                              ELSE 5 + i.r2 % 56 END AS Delay1
) c
CROSS APPLY (
    SELECT CASE b.PlanType0
             WHEN 1 THEN a.Total
             WHEN 2 THEN CAST(ROUND(a.Total * (30 + i.r4 % 41) / 100.0, 2) AS DECIMAL(11,2))
             WHEN 3 THEN CAST(ROUND(a.Total * (20 + i.r4 % 61) / 100.0, 2) AS DECIMAL(11,2))
             ELSE CAST(0 AS DECIMAL(11,2)) END AS Pay1Raw
) d
CROSS APPLY (
    -- захист: частина має бути більшою за 0 і меншою за суму рахунку, інакше вважаємо оплату повною
    SELECT CASE WHEN b.PlanType0 IN (2, 3) AND (d.Pay1Raw <= 0 OR d.Pay1Raw >= a.Total) THEN 1 ELSE b.PlanType0 END AS PlanType,
           CASE WHEN b.PlanType0 IN (2, 3) AND (d.Pay1Raw <= 0 OR d.Pay1Raw >= a.Total) THEN a.Total ELSE d.Pay1Raw END AS Pay1
) e
CROSS APPLY (
    SELECT DATEADD(SECOND, i.r5 % 86400, CAST(DATEADD(DAY, c.Delay1, i.IssueDate) AS DATETIME2(0))) AS Pay1DT
) t1
CROSS APPLY (
    SELECT DATEADD(SECOND, i.r6 % 86400, CAST(DATEADD(DAY, c.Delay1 + 5 + i.r3 % 36, i.IssueDate) AS DATETIME2(0))) AS Pay2DT
) t2
CROSS APPLY (
    SELECT CASE WHEN e.PlanType <> 4 AND t1.Pay1DT <= @Horizon THEN 1 ELSE 0 END AS Valid1,
           CASE WHEN e.PlanType = 2  AND t1.Pay1DT <= @Horizon AND t2.Pay2DT <= @Horizon THEN 1 ELSE 0 END AS Valid2
) v;

DROP TABLE #Inv;

-- ---------- 4. Вставка рахунків (з готовими PaidAmount і статусом) ----------
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Вставка в dbo.Invoices...';

SET IDENTITY_INSERT dbo.Invoices ON;

INSERT dbo.Invoices (InvoiceID, SubscriberID, BillingYear, BillingMonth, IssueDate, DueDate,
                     ChannelsAmount, MoviesAmount, PaidAmount, InvoiceStatus)
SELECT p.InvoiceID, p.SubscriberID, p.BillingYear, p.BillingMonth, p.IssueDate, p.DueDate,
       p.ChannelsAmount, p.MoviesAmount,
       CAST(pd.Paid AS DECIMAL(10,2)),
       CASE WHEN pd.Paid >= p.Total  THEN 'Paid'
            WHEN p.DueDate < @AsOf   THEN 'Overdue'
            WHEN pd.Paid > 0         THEN 'PartiallyPaid'
            ELSE 'Unpaid' END
FROM #Plan p
CROSS APPLY (
    SELECT CASE WHEN p.Valid1 = 1 THEN p.Pay1 ELSE CAST(0 AS DECIMAL(11,2)) END
         + CASE WHEN p.Valid2 = 1 THEN p.Pay2 ELSE CAST(0 AS DECIMAL(11,2)) END AS Paid
) pd
ORDER BY p.InvoiceID;

SET IDENTITY_INSERT dbo.Invoices OFF;

-- ---------- 5. Вставка платежів ----------
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Вставка в dbo.Payments...';

INSERT dbo.Payments (InvoiceID, SubscriberID, PaymentDateTime, Amount, PaymentMethod, TransactionCode)
SELECT u.InvoiceID, u.SubscriberID, u.PaymentDateTime, CAST(u.Amount AS DECIMAL(10,2)),
       CASE WHEN u.rm % 100 < 45 THEN 'Card'
            WHEN u.rm % 100 < 65 THEN 'Terminal'
            WHEN u.rm % 100 < 75 THEN 'BankTransfer'
            WHEN YEAR(u.PaymentDateTime) < 2023 THEN 'Card'      -- мобільних гаманців ще не було
            WHEN u.rm % 100 < 88 THEN 'ApplePay'
            ELSE 'GooglePay' END,
       'TX' + RIGHT('00000000' + CAST(u.rn AS VARCHAR(10)), 8)
FROM (
    SELECT x.*, ROW_NUMBER() OVER (ORDER BY x.PaymentDateTime, x.InvoiceID, x.Part) AS rn
    FROM (
        SELECT InvoiceID, SubscriberID, Pay1DT AS PaymentDateTime, Pay1 AS Amount, r7 AS rm, 1 AS Part
        FROM #Plan WHERE Valid1 = 1
        UNION ALL
        SELECT InvoiceID, SubscriberID, Pay2DT, Pay2, r8, 2
        FROM #Plan WHERE Valid2 = 1
    ) x
) u
ORDER BY u.PaymentDateTime, u.InvoiceID, u.Part;

-- ---------- Підсумок ----------
SELECT COUNT(*) AS Invoices, SUM(TotalAmount) AS Billed, SUM(PaidAmount) AS Paid,
       CAST(100.0 * SUM(PaidAmount) / SUM(TotalAmount) AS DECIMAL(5,2)) AS PaidPercent
FROM dbo.Invoices;

SELECT InvoiceStatus, COUNT(*) AS Invoices, SUM(TotalAmount - PaidAmount) AS Outstanding
FROM dbo.Invoices GROUP BY InvoiceStatus ORDER BY Invoices DESC;

SELECT COUNT(*) AS Payments, MIN(PaymentDateTime) AS FirstPayment, MAX(PaymentDateTime) AS LastPayment FROM dbo.Payments;

SELECT PaymentMethod, COUNT(*) AS Payments FROM dbo.Payments GROUP BY PaymentMethod ORDER BY Payments DESC;

PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Готово: рахунки та платежі створено.';