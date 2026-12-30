/* ============================================================
   CREATE_DW_PROCEDURES.sql
   Процедури аудиту ETL (викликаються з пакетів SSIS через Execute SQL Task)
   ============================================================ */
USE CableTV_DW;
GO

-- Початок партії завантаження: повертає BatchID
CREATE OR ALTER PROCEDURE audit.usp_BatchStart
    @BatchName NVARCHAR(100),
    @LoadType  VARCHAR(20),
    @BatchID   INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO audit.ETLBatch (BatchName, LoadType, StartTime, Status)
    VALUES (@BatchName, @LoadType, SYSDATETIME(), 'Running');

    SET @BatchID = CAST(SCOPE_IDENTITY() AS INT);
END;
GO

-- Завершення партії
CREATE OR ALTER PROCEDURE audit.usp_BatchEnd
    @BatchID INT,
    @Status  VARCHAR(20),
    @Message NVARCHAR(2000) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE audit.ETLBatch
    SET EndTime = SYSDATETIME(),
        Status  = @Status,
        Message = @Message
    WHERE BatchID = @BatchID;
END;
GO

-- Початок пакета/завдання: повертає LogID
CREATE OR ALTER PROCEDURE audit.usp_PackageStart
    @BatchID     INT,
    @PackageName NVARCHAR(200),
    @TaskName    NVARCHAR(200) = NULL,
    @TargetTable SYSNAME       = NULL,
    @LogID       BIGINT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO audit.PackageLog (BatchID, PackageName, TaskName, TargetTable, StartTime, Status)
    VALUES (@BatchID, @PackageName, @TaskName, @TargetTable, SYSDATETIME(), 'Running');

    SET @LogID = SCOPE_IDENTITY();
END;
GO

-- Завершення пакета/завдання з лічильниками рядків
CREATE OR ALTER PROCEDURE audit.usp_PackageEnd
    @LogID         BIGINT,
    @Status        VARCHAR(20),
    @RowsExtracted INT            = NULL,
    @RowsInserted  INT            = NULL,
    @RowsUpdated   INT            = NULL,
    @RowsRejected  INT            = NULL,
    @ErrorMessage  NVARCHAR(4000) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE audit.PackageLog
    SET EndTime       = SYSDATETIME(),
        Status        = @Status,
        RowsExtracted = @RowsExtracted,
        RowsInserted  = @RowsInserted,
        RowsUpdated   = @RowsUpdated,
        RowsRejected  = @RowsRejected,
        ErrorMessage  = @ErrorMessage
    WHERE LogID = @LogID;
END;
GO

-- Запис помилки з обробника подій OnError
CREATE OR ALTER PROCEDURE audit.usp_LogError
    @BatchID          INT            = NULL,
    @PackageName      NVARCHAR(200)  = NULL,
    @SourceName       NVARCHAR(200)  = NULL,
    @ErrorCode        INT            = NULL,
    @ErrorDescription NVARCHAR(4000) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO audit.ErrorLog (BatchID, PackageName, SourceName, ErrorCode, ErrorDescription)
    VALUES (@BatchID, @PackageName, @SourceName, @ErrorCode, @ErrorDescription);
END;
GO

-- Запис відхиленого рядка
CREATE OR ALTER PROCEDURE audit.usp_LogReject
    @BatchID          INT           = NULL,
    @SourceTable      SYSNAME,
    @SourceKey        NVARCHAR(100) = NULL,
    @ErrorCode        INT           = NULL,
    @ErrorColumn      INT           = NULL,
    @ErrorDescription NVARCHAR(500) = NULL,
    @RowData          NVARCHAR(MAX) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO audit.RejectedRows (BatchID, SourceTable, SourceKey, ErrorCode, ErrorColumn, ErrorDescription, RowData)
    VALUES (@BatchID, @SourceTable, @SourceKey, @ErrorCode, @ErrorColumn, @ErrorDescription, @RowData);
END;
GO

-- Оновлення водяного знака після успішного завантаження факт-таблиці
CREATE OR ALTER PROCEDURE etl.usp_SetWatermark
    @TableName     SYSNAME,
    @LastLoadedKey BIGINT,
    @BatchID       INT
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE etl.Watermark
    SET LastLoadedKey = @LastLoadedKey,
        LastLoadedAt  = SYSDATETIME(),
        LastBatchID   = @BatchID
    WHERE TableName = @TableName;

    IF @@ROWCOUNT = 0
        INSERT INTO etl.Watermark (TableName, LastLoadedKey, LastLoadedAt, LastBatchID)
        VALUES (@TableName, @LastLoadedKey, SYSDATETIME(), @BatchID);
END;
GO