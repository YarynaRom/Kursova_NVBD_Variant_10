/* ============================================================
   05_MovieOrders.sql
   ~1 250 000 замовлень кінофільмів.
   Реалістичність:
     - кількість замовлень залежить від рівня активності абонента
       (низька : середня : висока = 1 : 3 : 6) та тривалості його періоду;
     - популярність фільмів - закон Ципфа (кілька хітів, довгий хвіст), новинки популярніші;
     - 45% замовлень - з улюбленого жанру абонента (для звіту "Споживча орієнтація");
     - сезонність: грудень/січень/листопад та вихідні популярніші;
     - вечірній пік (18:00-23:59);
     - замовлення лише в період дії договору й лише після додавання фільму в каталог;
     - статуси: 96% Completed, 2.5% Cancelled, 1.5% Refunded; 12% замовлень зі знижкою 20%.
   Запускати після 04_SubscriberChannels.sql
   ============================================================ */
USE CableTV_OLTP;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF EXISTS (SELECT 1 FROM sys.triggers WHERE parent_class = 1 AND is_disabled = 0)
    THROW 51040, N'Тригери ввімкнені. Спочатку виконайте BULK_LOAD_PREPARE.sql (інакше тригер замовлень відхилить історичні дані).', 1;
IF OBJECT_ID(N'gen.SubscriberProfile') IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.Movies) OR NOT EXISTS (SELECT 1 FROM dbo.Subscribers)
    THROW 51041, N'Спочатку виконайте скрипти 01-04.', 1;
IF EXISTS (SELECT 1 FROM dbo.MovieOrders)
    THROW 51042, N'Таблиця MovieOrders уже заповнена. Для повторного запуску виконайте 00_ResetData.sql.', 1;

DECLARE @TargetOrders FLOAT = 1250000;
DECLARE @Monday DATE = '1900-01-01';   -- понеділок: для визначення дня тижня незалежно від @@DATEFIRST

-- ---------- 1. Популярність фільмів ----------
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Ваги популярності фільмів...';

SELECT m.MovieID, m.GenreID, m.AddedDate, m.RentalPrice, m.ReleaseYear,
       ROW_NUMBER() OVER (ORDER BY NEWID()) AS PopRank          -- випадкова перестановка = місце в рейтингу
INTO #MP
FROM dbo.Movies m;

SELECT MovieID, GenreID, AddedDate, RentalPrice,
       (1000000.0 / POWER(CAST(PopRank AS FLOAT), 0.75))
         * CASE WHEN ReleaseYear >= 2023 THEN 1.6 WHEN ReleaseYear >= 2018 THEN 1.2 ELSE 1.0 END AS W
INTO #MW
FROM #MP;
CREATE UNIQUE CLUSTERED INDEX IX_MW ON #MW (MovieID);

-- Накопичені ваги: для вибору фільму методом "зворотної функції розподілу"
SELECT MovieID, SUM(W) OVER (ORDER BY MovieID ROWS UNBOUNDED PRECEDING) AS CumEnd
INTO #CumAll
FROM #MW;
CREATE UNIQUE CLUSTERED INDEX IX_CumAll ON #CumAll (CumEnd);

SELECT GenreID, MovieID, SUM(W) OVER (PARTITION BY GenreID ORDER BY MovieID ROWS UNBOUNDED PRECEDING) AS CumEnd
INTO #CumG
FROM #MW;
CREATE UNIQUE CLUSTERED INDEX IX_CumG ON #CumG (GenreID, CumEnd);

SELECT GenreID, MAX(CumEnd) AS Tot INTO #GenreTot FROM #CumG GROUP BY GenreID;
CREATE UNIQUE CLUSTERED INDEX IX_GenreTot ON #GenreTot (GenreID);

DECLARE @TotAll FLOAT = (SELECT MAX(CumEnd) FROM #CumAll);

-- Фільми зі стартового каталогу (резерв на випадок, коли не вдалося підібрати доступний фільм)
SELECT MovieID, ROW_NUMBER() OVER (ORDER BY MovieID) AS Rn
INTO #Base
FROM #MW
WHERE AddedDate < '2022-01-01';
CREATE UNIQUE CLUSTERED INDEX IX_Base ON #Base (Rn);
DECLARE @NBase INT = (SELECT COUNT(*) FROM #Base);
IF @NBase = 0 THROW 51043, N'У каталозі немає фільмів, доданих до 2022-01-01.', 1;

-- ---------- 2. Скільки замовлень у кожного абонента ----------
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Розрахунок кількості замовлень на абонента...';

DECLARE @Scale FLOAT = (
    SELECT @TargetOrders / SUM(CAST(CASE p.ActivityLevel WHEN 1 THEN 1 WHEN 2 THEN 3 ELSE 6 END AS FLOAT)
                               * (DATEDIFF(DAY, p.WindowStart, p.WindowEnd) + 1))
    FROM gen.SubscriberProfile p
);

SELECT p.SubscriberID, p.WindowStart, p.WindowEnd, p.FavGenreID,
       CAST(FLOOR(@Scale * (CASE p.ActivityLevel WHEN 1 THEN 1 WHEN 2 THEN 3 ELSE 6 END)
                         * (DATEDIFF(DAY, p.WindowStart, p.WindowEnd) + 1)
                  + ((CHECKSUM(NEWID()) & 2147483647) % 10000) / 10000.0) AS INT) AS OrderCount
INTO #Cnt
FROM gen.SubscriberProfile p;

DELETE FROM #Cnt WHERE OrderCount <= 0;

DECLARE @MaxCnt INT = (SELECT MAX(OrderCount) FROM #Cnt);
SELECT TOP (@MaxCnt) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS n
INTO #Nums
FROM sys.all_columns a CROSS JOIN sys.all_columns b;
CREATE UNIQUE CLUSTERED INDEX IX_Nums ON #Nums (n);

-- ---------- 3. Розгортання: по рядку на кожне замовлення ----------
SELECT c.SubscriberID, c.WindowStart, c.WindowEnd, c.FavGenreID,
       (CHECKSUM(NEWID()) & 2147483647) AS r1,  (CHECKSUM(NEWID()) & 2147483647) AS r2,
       (CHECKSUM(NEWID()) & 2147483647) AS r3,  (CHECKSUM(NEWID()) & 2147483647) AS r4,
       (CHECKSUM(NEWID()) & 2147483647) AS r5,  (CHECKSUM(NEWID()) & 2147483647) AS r6,
       (CHECKSUM(NEWID()) & 2147483647) AS r7,  (CHECKSUM(NEWID()) & 2147483647) AS r8,
       (CHECKSUM(NEWID()) & 2147483647) AS r9,  (CHECKSUM(NEWID()) & 2147483647) AS r10,
       (CHECKSUM(NEWID()) & 2147483647) AS r11, (CHECKSUM(NEWID()) & 2147483647) AS r12
INTO #O
FROM #Cnt c
JOIN #Nums n ON n.n <= c.OrderCount;

DECLARE @Rows INT = (SELECT COUNT(*) FROM #O);
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Заплановано замовлень: ' + CAST(@Rows AS NVARCHAR(20));

-- ---------- 4. Дата й час замовлення (сезонність, вихідні, вечірній пік) ----------
SELECT o.SubscriberID, o.FavGenreID,
       fd.OrderDate,
       DATEADD(SECOND, t.Secs, CAST(fd.OrderDate AS DATETIME2(0)))      AS OrderDateTime,
       CASE WHEN o.r7 % 100 < 45 THEN 1 ELSE 0 END                      AS UseFav,
       o.r8  AS u1,        -- випадкове число для вибору фільму (загальна популярність)
       o.r9  AS u2,        -- випадкове число для вибору фільму (улюблений жанр)
       o.r10 AS rStatus,
       o.r11 AS rPromo,
       o.r12 AS rWatch,
       CAST(NULL AS INT) AS MovieID
INTO #O3
FROM #O o
CROSS APPLY (SELECT DATEDIFF(DAY, o.WindowStart, o.WindowEnd) + 1 AS Span) sp
CROSS APPLY (SELECT DATEADD(DAY, o.r1 % sp.Span, o.WindowStart) AS D1) d1
CROSS APPLY (
    -- ймовірність "прийняти" день: місяць x день тижня (у відсотках від максимуму)
    SELECT CHOOSE(MONTH(d1.D1), 88, 81, 77, 73, 69, 65, 65, 69, 73, 81, 85, 100)
         * CHOOSE(DATEDIFF(DAY, @Monday, d1.D1) % 7 + 1, 65, 65, 65, 69, 85, 100, 92) / 100 AS W100
) w
CROSS APPLY (
    SELECT CASE WHEN o.r2 % 100 < w.W100 THEN d1.D1
                ELSE DATEADD(DAY, o.r3 % sp.Span, o.WindowStart) END AS OrderDate
) fd
CROSS APPLY (
    SELECT (CASE WHEN o.r4 % 100 < 5  THEN o.r5 % 8
                 WHEN o.r4 % 100 < 15 THEN 8 + o.r5 % 4
                 WHEN o.r4 % 100 < 40 THEN 12 + o.r5 % 6
                 ELSE 18 + o.r5 % 6 END) * 3600 + (o.r6 % 3600) AS Secs
) t;

DROP TABLE #O;

-- ---------- 5. Вибір фільму ----------
-- Спершу кожному замовленню підбираємо фільм; якщо фільм ще не був у каталозі на дату замовлення,
-- вибір повторюється (до 6 разів), потім береться фільм зі стартового каталогу.
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Вибір фільмів...';

DECLARE @Pass INT = 0;
WHILE @Pass < 6
BEGIN
    UPDATE o
    SET u1 = (CHECKSUM(NEWID()) & 2147483647),
        u2 = (CHECKSUM(NEWID()) & 2147483647)
    FROM #O3 o
    LEFT JOIN #MW m ON m.MovieID = o.MovieID
    WHERE o.MovieID IS NULL OR m.AddedDate > o.OrderDate;

    -- без улюбленого жанру: вибір за загальною популярністю
    UPDATE o
    SET MovieID = x.MovieID
    FROM #O3 o
    LEFT JOIN #MW m ON m.MovieID = o.MovieID
    CROSS APPLY (
        SELECT TOP (1) c.MovieID
        FROM #CumAll c
        WHERE c.CumEnd > ((o.u1 % 1000000) / 1000000.0) * @TotAll
        ORDER BY c.CumEnd
    ) x
    WHERE o.UseFav = 0 AND (o.MovieID IS NULL OR m.AddedDate > o.OrderDate);

    -- з улюбленого жанру: вибір за популярністю всередині жанру
    UPDATE o
    SET MovieID = x.MovieID
    FROM #O3 o
    LEFT JOIN #MW m ON m.MovieID = o.MovieID
    JOIN #GenreTot gt ON gt.GenreID = o.FavGenreID
    CROSS APPLY (
        SELECT TOP (1) c.MovieID
        FROM #CumG c
        WHERE c.GenreID = o.FavGenreID
          AND c.CumEnd > ((o.u2 % 1000000) / 1000000.0) * gt.Tot
        ORDER BY c.CumEnd
    ) x
    WHERE o.UseFav = 1 AND (o.MovieID IS NULL OR m.AddedDate > o.OrderDate);

    SET @Pass += 1;
END

DECLARE @Unfit INT = (SELECT COUNT(*) FROM #O3 o JOIN #MW m ON m.MovieID = o.MovieID WHERE m.AddedDate > o.OrderDate);
PRINT N'    Рядків без підходящого фільму після повторних спроб: ' + CAST(@Unfit AS NVARCHAR(20)) + N' (замінюємо фільмами зі стартового каталогу)';

UPDATE o
SET MovieID = b.MovieID
FROM #O3 o
JOIN #MW m   ON m.MovieID = o.MovieID
JOIN #Base b ON b.Rn = (o.u1 % @NBase) + 1
WHERE m.AddedDate > o.OrderDate;

-- ---------- 6. Вставка ----------
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Вставка в dbo.MovieOrders...';

INSERT dbo.MovieOrders (SubscriberID, MovieID, OrderDateTime, PriceCharged, WatchProgressPercent, OrderStatus)
SELECT o.SubscriberID,
       o.MovieID,
       o.OrderDateTime,
       CAST(ROUND(m.RentalPrice * CASE WHEN o.rPromo % 100 < 12 THEN 0.8 ELSE 1.0 END, 2) AS DECIMAL(10,2)),
       CASE st.Status
            WHEN 'Completed' THEN CASE WHEN o.rWatch % 100 < 55 THEN 100
                                       WHEN o.rWatch % 100 < 80 THEN 50 + (o.rWatch / 100) % 50
                                       ELSE 5 + (o.rWatch / 100) % 45 END
            WHEN 'Cancelled' THEN 0
            ELSE (o.rWatch / 100) % 31 END,
       st.Status
FROM #O3 o
JOIN #MW m ON m.MovieID = o.MovieID
CROSS APPLY (
    SELECT CASE WHEN o.rStatus % 1000 < 960 THEN 'Completed'
                WHEN o.rStatus % 1000 < 985 THEN 'Cancelled'
                ELSE 'Refunded' END AS Status
) st
ORDER BY o.OrderDateTime, o.SubscriberID;

-- ---------- Підсумок ----------
SELECT COUNT(*) AS TotalOrders, COUNT(DISTINCT SubscriberID) AS SubscribersWithOrders, COUNT(DISTINCT MovieID) AS MoviesOrdered,
       MIN(OrderDateTime) AS FirstOrder, MAX(OrderDateTime) AS LastOrder
FROM dbo.MovieOrders;

SELECT YEAR(OrderDateTime) AS OrderYear, COUNT(*) AS Orders, SUM(PriceCharged) AS Revenue
FROM dbo.MovieOrders WHERE OrderStatus = 'Completed'
GROUP BY YEAR(OrderDateTime) ORDER BY OrderYear;

SELECT OrderStatus, COUNT(*) AS Orders FROM dbo.MovieOrders GROUP BY OrderStatus;

SELECT TOP (10) m.Title, g.GenreName, COUNT(*) AS Orders
FROM dbo.MovieOrders mo
JOIN dbo.Movies m ON m.MovieID = mo.MovieID
JOIN dbo.Genres g ON g.GenreID = m.GenreID
GROUP BY m.Title, g.GenreName
ORDER BY Orders DESC;

PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Готово: замовлення фільмів створено.';