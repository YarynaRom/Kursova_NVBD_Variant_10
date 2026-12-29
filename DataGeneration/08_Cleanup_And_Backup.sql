/* ============================================================
   08_Cleanup_And_Backup.sql
   Запускати, коли 07_Verify.sql показав "OK" і ви задоволені даними.
     1. видаляє допоміжні таблиці генератора (схема gen);
     2. робить повну резервну копію бази (вимога завдання 2.3).
   Після цього скрипти 04-06 повторно запустити можна лише
   після 00_ResetData.sql і повторної генерації з 01.
   ============================================================ */
USE CableTV_OLTP;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

-- 1. Прибирання
IF SCHEMA_ID(N'gen') IS NOT NULL
BEGIN
    DROP TABLE IF EXISTS gen.SubscriberProfile;
    DROP TABLE IF EXISTS gen.GenreWeight;
    DROP TABLE IF EXISTS gen.GroupWeight;
    EXEC (N'DROP SCHEMA gen');
    PRINT N'Допоміжну схему gen видалено.';
END

-- 2. Резервна копія у стандартну папку резервних копій інстансу
DECLARE @BackupDir NVARCHAR(512);
EXEC master.dbo.xp_instance_regread
     N'HKEY_LOCAL_MACHINE',
     N'Software\Microsoft\MSSQLServer\MSSQLServer',
     N'BackupDirectory',
     @BackupDir OUTPUT;

IF @BackupDir IS NULL
    THROW 51080, N'Не вдалося визначити папку резервних копій. Задайте шлях вручну в команді BACKUP DATABASE нижче.', 1;

DECLARE @File NVARCHAR(600) = @BackupDir + N'\CableTV_OLTP_after_generation.bak';

BACKUP DATABASE CableTV_OLTP
TO DISK = @File
WITH INIT, COMPRESSION, CHECKSUM, STATS = 10,
     NAME = N'CableTV_OLTP: повна копія після генерації даних';

PRINT N'Резервну копію збережено: ' + @File;

-- Перевірка цілісності копії
RESTORE VERIFYONLY FROM DISK = @File WITH CHECKSUM;
PRINT N'Копію перевірено (RESTORE VERIFYONLY).';