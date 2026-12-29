/* ============================================================
   04_SubscriberChannels.sql
   Історія підключень каналів (~400 000 рядків).
   Логіка:
     - кожен абонент має 2-5 різних каналів;
     - перший канал підключається в день договору, решта - випадково протягом дії договору;
     - 55% виборів - канали улюбленої групи абонента, решта - за популярністю
       (загальнонаціональні та новинні канали популярніші за бізнесові);
     - частина підключень скасовується (18% перших, 38% наступних);
     - при розірванні договору всі канали, що лишились, відключаються датою розірвання
       (так само, як це робить тригер TR_Subscribers_StatusSync);
     - ціна підключення з роками зростає (+5% на рік), частина клієнтів має знижку.
   Запускати після 03_Subscribers.sql
   ============================================================ */
USE CableTV_OLTP;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF EXISTS (SELECT 1 FROM sys.triggers WHERE parent_class = 1 AND is_disabled = 0)
    THROW 51030, N'Тригери ввімкнені. Спочатку виконайте BULK_LOAD_PREPARE.sql.', 1;
IF OBJECT_ID(N'gen.SubscriberProfile') IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.Subscribers)
    THROW 51031, N'Спочатку виконайте 03_Subscribers.sql.', 1;
IF EXISTS (SELECT 1 FROM dbo.SubscriberChannels)
    THROW 51032, N'Таблиця SubscriberChannels уже заповнена. Для повторного запуску виконайте 00_ResetData.sql.', 1;

DECLARE @HistoryEnd DATE = '2026-12-28';
DECLARE @NChannels  INT  = (SELECT COUNT(*) FROM dbo.Channels);

PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Підготовка довідників каналів...';

-- Канали з номером усередині групи
SELECT ChannelID, GroupID, MonthlyPrice,
       ROW_NUMBER() OVER (PARTITION BY GroupID ORDER BY ChannelID) - 1 AS GrpIdx
INTO #Ch
FROM dbo.Channels;
CREATE UNIQUE CLUSTERED INDEX IX_Ch ON #Ch (GroupID, GrpIdx);

SELECT GroupID, COUNT(*) AS Cnt INTO #GrpCnt FROM dbo.Channels GROUP BY GroupID;
CREATE UNIQUE CLUSTERED INDEX IX_GrpCnt ON #GrpCnt (GroupID);

-- Канали зі наскрізним номером (для вибору за популярністю)
SELECT ChannelID, MonthlyPrice, ROW_NUMBER() OVER (ORDER BY ChannelID) AS Rn
INTO #ChAll
FROM dbo.Channels;
CREATE UNIQUE CLUSTERED INDEX IX_ChAll ON #ChAll (Rn);

-- Скільки каналів у абонента (2..5)
SELECT p.SubscriberID, 2 + ((CHECKSUM(NEWID()) & 2147483647) % 4) AS K
INTO #SubK
FROM gen.SubscriberProfile p;

-- Розгортання: по рядку на кожен "слот" підключення
SELECT sk.SubscriberID, v.Slot,
       (CHECKSUM(NEWID()) & 2147483647) AS r1,
       (CHECKSUM(NEWID()) & 2147483647) AS r2,
       (CHECKSUM(NEWID()) & 2147483647) AS r3,
       (CHECKSUM(NEWID()) & 2147483647) AS r4,
       (CHECKSUM(NEWID()) & 2147483647) AS r5,
       (CHECKSUM(NEWID()) & 2147483647) AS r6,
       (CHECKSUM(NEWID()) & 2147483647) AS r7
INTO #SC
FROM #SubK sk
JOIN (VALUES (1), (2), (3), (4), (5)) v(Slot) ON v.Slot <= sk.K;

PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Вибір каналів...';

-- Вибір каналу
SELECT sc.SubscriberID, sc.Slot,
       pick.ChannelID, pick.MonthlyPrice,
       s.ContractDate, s.TerminationDate, ce.ChannelEnd,
       sc.r4, sc.r5, sc.r6, sc.r7
INTO #SC2
FROM #SC sc
JOIN gen.SubscriberProfile p ON p.SubscriberID = sc.SubscriberID
JOIN dbo.Subscribers s       ON s.SubscriberID = sc.SubscriberID
JOIN #GrpCnt gc              ON gc.GroupID     = p.FavGroupID
CROSS APPLY (SELECT ISNULL(s.TerminationDate, @HistoryEnd) AS ChannelEnd) ce
-- популярність: u^1.6 зміщує вибір до каналів з малими номерами (загальнонаціональні, новини, кіно)
CROSS APPLY (
    SELECT CAST(1 + FLOOR(@NChannels * POWER(CAST((sc.r3 % 100000) / 100000.0 AS FLOAT), 1.6)) AS INT) AS SkewRn
) sk
JOIN #Ch cf    ON cf.GroupID = p.FavGroupID AND cf.GrpIdx = sc.r2 % gc.Cnt
JOIN #ChAll ca ON ca.Rn = sk.SkewRn
CROSS APPLY (
    SELECT CASE WHEN sc.r1 % 100 < 55 THEN cf.ChannelID    ELSE ca.ChannelID    END AS ChannelID,
           CASE WHEN sc.r1 % 100 < 55 THEN cf.MonthlyPrice ELSE ca.MonthlyPrice END AS MonthlyPrice
) pick;

-- Прибираємо повторні вибори того самого каналу для одного абонента
SELECT x.SubscriberID, x.Slot, x.ChannelID, x.MonthlyPrice, x.ContractDate, x.TerminationDate, x.ChannelEnd,
       x.r4, x.r5, x.r6, x.r7
INTO #SC3
FROM (
    SELECT t.*, ROW_NUMBER() OVER (PARTITION BY t.SubscriberID, t.ChannelID ORDER BY t.Slot) AS Dup
    FROM #SC2 t
) x
WHERE x.Dup = 1;

-- ---------- Вставка ----------
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Вставка в dbo.SubscriberChannels...';

INSERT dbo.SubscriberChannels (SubscriberID, ChannelID, ConnectedDate, DisconnectedDate, AgreedMonthlyPrice, SubscriptionStatus)
SELECT x.SubscriberID,
       x.ChannelID,
       cd.ConnectedDate,
       dd.DisconnectedDate,
       CAST(ROUND(x.MonthlyPrice * f.Factor, 2) AS DECIMAL(10,2)),
       CASE WHEN dd.DisconnectedDate IS NULL THEN 'Active' ELSE 'Cancelled' END
FROM #SC3 x
CROSS APPLY (
    -- перший канал - у день договору, решта - випадкова дата протягом дії договору
    SELECT CASE WHEN x.Slot = 1 THEN x.ContractDate
                ELSE DATEADD(DAY, x.r4 % (DATEDIFF(DAY, x.ContractDate, x.ChannelEnd) + 1), x.ContractDate) END AS ConnectedDate
) cd
CROSS APPLY (
    -- чи буде добровільне відключення (не раніше ніж через 30 днів)
    SELECT CASE WHEN (x.Slot = 1 AND x.r5 % 100 < 18) OR (x.Slot > 1 AND x.r5 % 100 < 38)
                THEN DATEADD(DAY, 30, cd.ConnectedDate) END AS CancelFrom
) cf
CROSS APPLY (
    SELECT CASE WHEN cf.CancelFrom IS NOT NULL AND cf.CancelFrom <= x.ChannelEnd
                THEN DATEADD(DAY, x.r6 % (DATEDIFF(DAY, cf.CancelFrom, x.ChannelEnd) + 1), cf.CancelFrom)
                WHEN x.TerminationDate IS NOT NULL
                THEN x.TerminationDate END AS DisconnectedDate
) dd
CROSS APPLY (
    -- знижки (15% - у 25% підключень, 30% - у 5%) та щорічне подорожчання на 5%
    SELECT (CASE WHEN x.r7 % 100 < 25 THEN 0.85 WHEN x.r7 % 100 < 30 THEN 0.70 ELSE 1.0 END)
           * (1.0 + 0.05 * (CASE WHEN YEAR(cd.ConnectedDate) < 2022 THEN 0 ELSE YEAR(cd.ConnectedDate) - 2022 END)) AS Factor
) f
ORDER BY cd.ConnectedDate, x.SubscriberID;

-- ---------- Підсумок ----------
SELECT COUNT(*) AS Connections,
       SUM(CASE WHEN SubscriptionStatus = 'Active' THEN 1 ELSE 0 END)    AS ActiveConnections,
       SUM(CASE WHEN SubscriptionStatus = 'Cancelled' THEN 1 ELSE 0 END) AS CancelledConnections,
       COUNT(DISTINCT SubscriberID) AS SubscribersWithChannels
FROM dbo.SubscriberChannels;

SELECT TOP (10) g.GroupName, COUNT(*) AS Connections
FROM dbo.SubscriberChannels sc
JOIN dbo.Channels c ON c.ChannelID = sc.ChannelID
JOIN dbo.ChannelGroups g ON g.GroupID = c.GroupID
GROUP BY g.GroupName
ORDER BY Connections DESC;

PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Готово: підключення каналів створено.';