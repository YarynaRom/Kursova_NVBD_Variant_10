/* ============================================================
   CREATE_DATABASE.sql
   Створення OLTP-бази даних CableTV_OLTP (варіант 10)
   УВАГА: якщо база вже існує - вона буде ВИДАЛЕНА разом з даними.
   ============================================================ */
USE master;
GO

IF DB_ID(N'CableTV_OLTP') IS NOT NULL
BEGIN
    ALTER DATABASE CableTV_OLTP SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE CableTV_OLTP;
END
GO

-- Файли створюються в стандартних папках інстансу.
-- Початковий розмір задано наперед, щоб генерація 1 млн+ рядків
-- не витрачала час на постійне автозбільшення файлів.
DECLARE @DataPath NVARCHAR(260) = CAST(SERVERPROPERTY('InstanceDefaultDataPath') AS NVARCHAR(260));
DECLARE @LogPath  NVARCHAR(260) = CAST(SERVERPROPERTY('InstanceDefaultLogPath')  AS NVARCHAR(260));

DECLARE @sql NVARCHAR(MAX) = N'
CREATE DATABASE CableTV_OLTP
ON PRIMARY
(
    NAME = N''CableTV_OLTP'',
    FILENAME = N''' + @DataPath + N'CableTV_OLTP.mdf'',
    SIZE = 4GB,
    FILEGROWTH = 512MB
)
LOG ON
(
    NAME = N''CableTV_OLTP_log'',
    FILENAME = N''' + @LogPath + N'CableTV_OLTP_log.ldf'',
    SIZE = 2GB,
    FILEGROWTH = 512MB
);';

EXEC sys.sp_executesql @sql;
GO

-- SIMPLE: журнал не розростається під час масового завантаження
ALTER DATABASE CableTV_OLTP SET RECOVERY SIMPLE;
GO