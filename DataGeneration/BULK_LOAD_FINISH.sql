/* ============================================================
   BULK_LOAD_FINISH.sql
   Запускати ПІСЛЯ генерації даних.
   Перебудовує індекси, вмикає тригери, перевіряє цілісність
   і виводить кількість рядків у таблицях.
   ============================================================ */
USE CableTV_OLTP;
GO

-- 1. Перебудова всіх індексів (відновлює і вимкнені)
DECLARE @sql NVARCHAR(MAX) = N'';

SELECT @sql += N'ALTER INDEX ALL ON ' + QUOTENAME(SCHEMA_NAME(schema_id)) + N'.' + QUOTENAME(name) + N' REBUILD;' + CHAR(10)
FROM sys.tables;

EXEC sys.sp_executesql @sql;
GO

-- 2. Увімкнення тригерів
ENABLE TRIGGER dbo.TR_MovieOrders_CheckActiveSubscriber ON dbo.MovieOrders;
ENABLE TRIGGER dbo.TR_Payments_UpdateInvoice            ON dbo.Payments;
ENABLE TRIGGER dbo.TR_Subscribers_StatusSync            ON dbo.Subscribers;
GO

-- 3. Оновлення статистики
EXEC sys.sp_updatestats;
GO

-- 4. Перевірка всіх обмежень (порожній результат = помилок немає)
DBCC CHECKCONSTRAINTS WITH ALL_CONSTRAINTS;
GO

-- 5. Кількість рядків (для звіту та відео)
SELECT t.name AS TableName, SUM(p.rows) AS RowsCount
FROM sys.tables t
INNER JOIN sys.partitions p ON p.object_id = t.object_id AND p.index_id IN (0, 1)
GROUP BY t.name
ORDER BY RowsCount DESC;
GO