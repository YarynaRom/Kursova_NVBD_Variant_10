/* ============================================================
   BULK_LOAD_PREPARE.sql
   Запускати ПЕРЕД генерацією даних.
   Вимикає некластеризовані індекси та тригери, щоб вставка
   мільйонів рядків виконувалась у рази швидше.
   Обмеження UNIQUE, CHECK, FOREIGN KEY залишаються активними.
   Після генерації обов'язково запустити BULK_LOAD_FINISH.sql.
   ============================================================ */
USE CableTV_OLTP;
GO

-- 1. Вимкнення некластеризованих індексів (крім тих, що забезпечують PK/UNIQUE-обмеження)
DECLARE @sql NVARCHAR(MAX) = N'';

SELECT @sql += N'ALTER INDEX ' + QUOTENAME(i.name) + N' ON '
             + QUOTENAME(SCHEMA_NAME(t.schema_id)) + N'.' + QUOTENAME(t.name) + N' DISABLE;' + CHAR(10)
FROM sys.indexes i
INNER JOIN sys.tables t ON t.object_id = i.object_id
WHERE i.type_desc = 'NONCLUSTERED'
  AND i.is_primary_key = 0
  AND i.is_unique_constraint = 0;

EXEC sys.sp_executesql @sql;
GO

-- 2. Вимкнення тригерів
DISABLE TRIGGER dbo.TR_MovieOrders_CheckActiveSubscriber ON dbo.MovieOrders;
DISABLE TRIGGER dbo.TR_Payments_UpdateInvoice            ON dbo.Payments;
DISABLE TRIGGER dbo.TR_Subscribers_StatusSync            ON dbo.Subscribers;
GO

PRINT N'Індекси та тригери вимкнено. Можна запускати генерацію даних.';
GO