/* ============================================================
   00_ResetData.sql
   Повне очищення даних (структура, обмеження й індекси лишаються).
   Запускайте лише якщо генерація обірвалася посеред шляху
   або потрібно згенерувати дані заново.
   Якщо даних уже багато (мільйони рядків), швидше
   перестворити базу скриптами CREATE_DATABASE ... CREATE_PROCEDURES.
   ============================================================ */
USE CableTV_OLTP;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

-- Порядок: спочатку дочірні таблиці, потім батьківські
DELETE FROM dbo.Payments;
DELETE FROM dbo.Invoices;
DELETE FROM dbo.MovieOrders;
DELETE FROM dbo.SubscriberChannels;
DELETE FROM dbo.Movies;
DELETE FROM dbo.Genres;
DELETE FROM dbo.Channels;
DELETE FROM dbo.ChannelGroups;
DELETE FROM dbo.Subscribers;

DBCC CHECKIDENT (N'dbo.Payments',           RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT (N'dbo.Invoices',           RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT (N'dbo.MovieOrders',        RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT (N'dbo.SubscriberChannels', RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT (N'dbo.Movies',             RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT (N'dbo.Genres',             RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT (N'dbo.Channels',           RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT (N'dbo.ChannelGroups',      RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT (N'dbo.Subscribers',        RESEED, 0) WITH NO_INFOMSGS;

-- Допоміжні таблиці генератора
IF SCHEMA_ID(N'gen') IS NOT NULL
BEGIN
    DROP TABLE IF EXISTS gen.SubscriberProfile;
    DROP TABLE IF EXISTS gen.GenreWeight;
    DROP TABLE IF EXISTS gen.GroupWeight;
END

PRINT N'Дані видалено, лічильники IDENTITY скинуто.';