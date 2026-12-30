/* ============================================================
   CREATE_DW_DATABASE.sql
   Створення бази сховища даних CableTV_DW (варіант 10)
   УВАГА: якщо база вже існує - вона буде ВИДАЛЕНА разом з даними.
   Порядок запуску скриптів сховища:
     1. CREATE_DW_DATABASE.sql
     2. CREATE_DW_TABLES.sql
     3. CREATE_DW_CONSTRAINTS_INDEXES.sql
     4. CREATE_DW_PROCEDURES.sql
     5. LOAD_DW_STATIC_DIMENSIONS.sql
   ============================================================ */
USE master;
GO

IF DB_ID(N'CableTV_DW') IS NOT NULL
BEGIN
    ALTER DATABASE CableTV_DW SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE CableTV_DW;
END
GO

-- Файли створюються в стандартних папках інстансу.
-- Розмір задано наперед, щоб завантаження 8+ млн рядків фактів
-- не витрачало час на постійне автозбільшення файлів.
DECLARE @DataPath NVARCHAR(260) = CAST(SERVERPROPERTY('InstanceDefaultDataPath') AS NVARCHAR(260));
DECLARE @LogPath  NVARCHAR(260) = CAST(SERVERPROPERTY('InstanceDefaultLogPath')  AS NVARCHAR(260));

DECLARE @sql NVARCHAR(MAX) = N'
CREATE DATABASE CableTV_DW
ON PRIMARY
(
    NAME = N''CableTV_DW'',
    FILENAME = N''' + @DataPath + N'CableTV_DW.mdf'',
    SIZE = 3GB,
    FILEGROWTH = 512MB
)
LOG ON
(
    NAME = N''CableTV_DW_log'',
    FILENAME = N''' + @LogPath + N'CableTV_DW_log.ldf'',
    SIZE = 1GB,
    FILEGROWTH = 256MB
);';

EXEC sys.sp_executesql @sql;
GO

-- SIMPLE: журнал не розростається під час масового завантаження (SSIS fast load)
ALTER DATABASE CableTV_DW SET RECOVERY SIMPLE;
GO