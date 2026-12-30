/* ============================================================
   CREATE_DW_TABLES.sql
   Таблиці сховища CableTV_DW (схема "зірка", варіант 10)

   Схеми:
     dbo   - виміри (Dim*) та таблиці фактів (Fact*)
     audit - журнали ETL (партії, пакети, відхилені рядки, помилки)
     etl   - службові таблиці керування завантаженням (водяні знаки)

   Таблиці фактів (5):
     FactMovieOrders        - замовлення кінофільмів (1 рядок = 1 замовлення)
     FactInvoices           - місячні рахунки       (1 рядок = 1 рахунок)
     FactPayments           - платежі               (1 рядок = 1 платіж)
     FactSubscriptionEvents - підключення/відключення каналів (1 рядок = 1 подія)
     FactSubscriberEvents   - укладення/розірвання договорів  (1 рядок = 1 подія)

   Виміри (9):
     DimDate, DimTime, DimSubscriber (SCD Type 2), DimChannel, DimMovie,
     DimOrderStatus, DimInvoiceStatus, DimPaymentMethod, DimEventType
   ============================================================ */
USE CableTV_DW;
GO

CREATE SCHEMA audit AUTHORIZATION dbo;
GO
CREATE SCHEMA etl AUTHORIZATION dbo;
GO

/* ===================== ЖУРНАЛИ ETL (схема audit) ===================== */

-- Одна партія = один запуск головного пакета
CREATE TABLE audit.ETLBatch (
    BatchID    INT IDENTITY(1,1) NOT NULL,
    BatchName  NVARCHAR(100)     NOT NULL,
    LoadType   VARCHAR(20)       NOT NULL,
    StartTime  DATETIME2(0)      NOT NULL CONSTRAINT DF_ETLBatch_Start  DEFAULT (SYSDATETIME()),
    EndTime    DATETIME2(0)      NULL,
    Status     VARCHAR(20)       NOT NULL CONSTRAINT DF_ETLBatch_Status DEFAULT ('Running'),
    Message    NVARCHAR(2000)    NULL,
    CONSTRAINT PK_ETLBatch PRIMARY KEY CLUSTERED (BatchID),
    CONSTRAINT CK_ETLBatch_LoadType CHECK (LoadType IN ('Seed', 'Initial', 'Incremental')),
    CONSTRAINT CK_ETLBatch_Status   CHECK (Status   IN ('Running', 'Succeeded', 'Failed'))
);
GO

-- Журнал виконання пакетів/завдань: скільки рядків прочитано, вставлено, оновлено, відхилено
CREATE TABLE audit.PackageLog (
    LogID          BIGINT IDENTITY(1,1) NOT NULL,
    BatchID        INT                  NOT NULL,
    PackageName    NVARCHAR(200)        NOT NULL,
    TaskName       NVARCHAR(200)        NULL,
    TargetTable    SYSNAME              NULL,
    StartTime      DATETIME2(3)         NOT NULL CONSTRAINT DF_PackageLog_Start  DEFAULT (SYSDATETIME()),
    EndTime        DATETIME2(3)         NULL,
    Status         VARCHAR(20)          NOT NULL CONSTRAINT DF_PackageLog_Status DEFAULT ('Running'),
    RowsExtracted  INT                  NULL,
    RowsInserted   INT                  NULL,
    RowsUpdated    INT                  NULL,
    RowsRejected   INT                  NULL,
    ErrorMessage   NVARCHAR(4000)       NULL,
    CONSTRAINT PK_PackageLog PRIMARY KEY CLUSTERED (LogID),
    CONSTRAINT FK_PackageLog_Batch FOREIGN KEY (BatchID) REFERENCES audit.ETLBatch (BatchID),
    CONSTRAINT CK_PackageLog_Status CHECK (Status IN ('Running', 'Succeeded', 'Failed'))
);
GO

-- Рядки, відхилені під час потоку даних (помилкові значення, порушення правил якості)
CREATE TABLE audit.RejectedRows (
    RejectID          BIGINT IDENTITY(1,1) NOT NULL,
    BatchID           INT                  NULL,
    SourceTable       SYSNAME              NOT NULL,
    SourceKey         NVARCHAR(100)        NULL,
    ErrorCode         INT                  NULL,
    ErrorColumn       INT                  NULL,
    ErrorDescription  NVARCHAR(500)        NULL,
    RowData           NVARCHAR(MAX)        NULL,
    RejectedAt        DATETIME2(0)         NOT NULL CONSTRAINT DF_RejectedRows_At DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_RejectedRows PRIMARY KEY CLUSTERED (RejectID)
);
GO

-- Помилки, перехоплені обробником подій OnError
CREATE TABLE audit.ErrorLog (
    ErrorLogID        BIGINT IDENTITY(1,1) NOT NULL,
    BatchID           INT                  NULL,
    PackageName       NVARCHAR(200)        NULL,
    SourceName        NVARCHAR(200)        NULL,
    ErrorCode         INT                  NULL,
    ErrorDescription  NVARCHAR(4000)       NULL,
    LoggedAt          DATETIME2(3)         NOT NULL CONSTRAINT DF_ErrorLog_At DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ErrorLog PRIMARY KEY CLUSTERED (ErrorLogID)
);
GO

/* ===================== КЕРУВАННЯ ЗАВАНТАЖЕННЯМ (схема etl) ===================== */

-- Водяний знак: найбільший ключ джерела, уже завантажений у факт-таблицю
CREATE TABLE etl.Watermark (
    TableName      SYSNAME       NOT NULL,
    LastLoadedKey  BIGINT        NOT NULL CONSTRAINT DF_Watermark_Key DEFAULT (0),
    LastLoadedAt   DATETIME2(0)  NULL,
    LastBatchID    INT           NULL,
    CONSTRAINT PK_Watermark PRIMARY KEY CLUSTERED (TableName)
);
GO

/* ===================== ВИМІРИ ===================== */

-- 1. Календар (ключ - дата у форматі YYYYMMDD)
CREATE TABLE dbo.DimDate (
    DateKey             INT           NOT NULL,
    FullDate            DATE          NOT NULL,
    CalendarYear        SMALLINT      NOT NULL,
    QuarterNumber       TINYINT       NOT NULL,
    QuarterName         NVARCHAR(10)  NOT NULL,
    MonthNumber         TINYINT       NOT NULL,
    MonthName           NVARCHAR(20)  NOT NULL,
    YearMonthKey        INT           NOT NULL,
    YearMonthName       NVARCHAR(30)  NOT NULL,
    FirstDayOfMonthKey  INT           NOT NULL,
    DayOfMonth          TINYINT       NOT NULL,
    DayOfWeekNumber     TINYINT       NOT NULL,   -- 1 = понеділок ... 7 = неділя
    DayName             NVARCHAR(20)  NOT NULL,
    IsoWeekNumber       TINYINT       NOT NULL,
    IsWeekend           BIT           NOT NULL,
    Season              NVARCHAR(10)  NOT NULL,
    CONSTRAINT PK_DimDate PRIMARY KEY CLUSTERED (DateKey),
    CONSTRAINT UQ_DimDate_FullDate UNIQUE (FullDate)
);
GO

-- 2. Час доби (з точністю до години)
CREATE TABLE dbo.DimTime (
    TimeKey       SMALLINT      NOT NULL,         -- година 0..23
    HourOfDay     TINYINT       NOT NULL,
    HourLabel     NVARCHAR(20)  NOT NULL,
    DayPart       NVARCHAR(20)  NOT NULL,
    DayPartOrder  TINYINT       NOT NULL,
    CONSTRAINT PK_DimTime PRIMARY KEY CLUSTERED (TimeKey)
);
GO

-- 3. Абоненти - SCD Type 2 (історія змін адреси та статусу)
--    Type 2: City, District, StreetAddress, AccountStatus
--    Type 1: ПІБ, телефон, e-mail, вікова група (перезаписуються у всіх версіях)
CREATE TABLE dbo.DimSubscriber (
    SubscriberKey      INT IDENTITY(1,1) NOT NULL,   -- сурогатний ключ версії запису
    SubscriberID       INT               NOT NULL,   -- бізнес-ключ з OLTP
    AccountNumber      VARCHAR(20)       NOT NULL,
    LastName           NVARCHAR(100)     NOT NULL,
    FirstName          NVARCHAR(100)     NOT NULL,
    MiddleName         NVARCHAR(100)     NULL,
    FullName           NVARCHAR(310)     NOT NULL,
    BirthDate          DATE              NULL,
    AgeGroup           NVARCHAR(40)      NOT NULL,
    Phone              VARCHAR(20)       NULL,
    Email              VARCHAR(150)      NULL,
    City               NVARCHAR(100)     NOT NULL,
    District           NVARCHAR(100)     NOT NULL,
    StreetAddress      NVARCHAR(250)     NOT NULL,
    ContractDate       DATE              NULL,
    ContractYear       SMALLINT          NULL,
    AccountStatus      VARCHAR(20)       NOT NULL,
    AccountStatusName  AS (CASE AccountStatus
                               WHEN 'Active'       THEN N'Активний'
                               WHEN 'Suspended'    THEN N'Призупинений'
                               WHEN 'Disconnected' THEN N'Відключений'
                               ELSE N'Невідомо' END),
    ValidFrom          DATE              NOT NULL,
    ValidTo            DATE              NOT NULL CONSTRAINT DF_DimSubscriber_ValidTo DEFAULT ('9999-12-31'),
    IsCurrent          BIT               NOT NULL,
    VersionNo          INT               NOT NULL CONSTRAINT DF_DimSubscriber_Version DEFAULT (1),
    RowHash            BINARY(32)        NOT NULL,   -- SHA2-256 від Type 2 атрибутів
    InsertBatchID      INT               NOT NULL,
    UpdateBatchID      INT               NULL,
    CONSTRAINT PK_DimSubscriber PRIMARY KEY CLUSTERED (SubscriberKey)
);
GO

-- 4. Канали (з денормалізованою групою каналів - зірка, а не сніжинка)
CREATE TABLE dbo.DimChannel (
    ChannelKey        INT IDENTITY(1,1) NOT NULL,
    ChannelID         INT               NOT NULL,
    ChannelName       NVARCHAR(150)     NOT NULL,
    ChannelNumber     INT               NOT NULL,
    Language          NVARCHAR(50)      NOT NULL,
    Resolution        VARCHAR(10)       NOT NULL,
    MonthlyPrice      DECIMAL(10,2)     NOT NULL,
    IsActive          BIT               NOT NULL,
    GroupID           INT               NOT NULL,
    GroupName         NVARCHAR(100)     NOT NULL,
    GroupDescription  NVARCHAR(500)     NULL,
    GroupBasePrice    DECIMAL(10,2)     NOT NULL,
    RowHash           BINARY(32)        NOT NULL,
    InsertBatchID     INT               NOT NULL,
    UpdateBatchID     INT               NULL,
    CONSTRAINT PK_DimChannel PRIMARY KEY CLUSTERED (ChannelKey),
    CONSTRAINT UQ_DimChannel_ChannelID UNIQUE (ChannelID)
);
GO

-- 5. Кінофільми (з денормалізованим жанром)
CREATE TABLE dbo.DimMovie (
    MovieKey         INT IDENTITY(1,1) NOT NULL,
    MovieID          INT               NOT NULL,
    Title            NVARCHAR(250)     NOT NULL,
    GenreID          INT               NOT NULL,
    GenreName        NVARCHAR(100)     NOT NULL,
    ReleaseYear      INT               NOT NULL,
    ReleaseDecade    NVARCHAR(20)      NOT NULL,
    DurationMinutes  INT               NOT NULL,
    DurationBand     NVARCHAR(40)      NOT NULL,
    Country          NVARCHAR(100)     NOT NULL,
    AgeRating        VARCHAR(10)       NOT NULL,
    IMDbRating       DECIMAL(3,1)      NOT NULL,
    RatingBand       NVARCHAR(40)      NOT NULL,
    RentalPrice      DECIMAL(10,2)     NOT NULL,
    AddedDate        DATE              NOT NULL,
    RowHash          BINARY(32)        NOT NULL,
    InsertBatchID    INT               NOT NULL,
    UpdateBatchID    INT               NULL,
    CONSTRAINT PK_DimMovie PRIMARY KEY CLUSTERED (MovieKey),
    CONSTRAINT UQ_DimMovie_MovieID UNIQUE (MovieID)
);
GO

-- 6. Статус замовлення фільму
CREATE TABLE dbo.DimOrderStatus (
    OrderStatusKey   SMALLINT      NOT NULL,
    OrderStatusCode  VARCHAR(20)   NOT NULL,
    OrderStatusName  NVARCHAR(50)  NOT NULL,
    IsRevenue        BIT           NOT NULL,       -- чи приносить дохід
    CONSTRAINT PK_DimOrderStatus PRIMARY KEY CLUSTERED (OrderStatusKey),
    CONSTRAINT UQ_DimOrderStatus_Code UNIQUE (OrderStatusCode)
);
GO

-- 7. Статус рахунку
CREATE TABLE dbo.DimInvoiceStatus (
    InvoiceStatusKey   SMALLINT      NOT NULL,
    InvoiceStatusCode  VARCHAR(20)   NOT NULL,
    InvoiceStatusName  NVARCHAR(50)  NOT NULL,
    IsSettled          BIT           NOT NULL,     -- чи повністю закрито
    CONSTRAINT PK_DimInvoiceStatus PRIMARY KEY CLUSTERED (InvoiceStatusKey),
    CONSTRAINT UQ_DimInvoiceStatus_Code UNIQUE (InvoiceStatusCode)
);
GO

-- 8. Спосіб оплати
CREATE TABLE dbo.DimPaymentMethod (
    PaymentMethodKey   SMALLINT      NOT NULL,
    PaymentMethodCode  VARCHAR(30)   NOT NULL,
    PaymentMethodName  NVARCHAR(60)  NOT NULL,
    MethodGroup        NVARCHAR(60)  NOT NULL,
    CONSTRAINT PK_DimPaymentMethod PRIMARY KEY CLUSTERED (PaymentMethodKey),
    CONSTRAINT UQ_DimPaymentMethod_Code UNIQUE (PaymentMethodCode)
);
GO

-- 9. Тип події (спільний для обох таблиць подій)
CREATE TABLE dbo.DimEventType (
    EventTypeKey   SMALLINT      NOT NULL,
    EventTypeCode  VARCHAR(30)   NOT NULL,
    EventTypeName  NVARCHAR(60)  NOT NULL,
    EventCategory  NVARCHAR(30)  NOT NULL,
    Direction      SMALLINT      NOT NULL,         -- +1 приріст, -1 спад
    CONSTRAINT PK_DimEventType PRIMARY KEY CLUSTERED (EventTypeKey),
    CONSTRAINT UQ_DimEventType_Code UNIQUE (EventTypeCode)
);
GO

/* ===================== ТАБЛИЦІ ФАКТІВ ===================== */
-- PRIMARY KEY - NONCLUSTERED по бізнес-ключу (швидкий пошук для оновлень),
-- кластеризований індекс по даті створюється у CREATE_DW_CONSTRAINTS_INDEXES.sql
-- (його використовують партиції куба, які вибирають діапазони дат).

-- Факт 1. Замовлення кінофільмів
CREATE TABLE dbo.FactMovieOrders (
    OrderID              BIGINT         NOT NULL,   -- вироджений вимір
    OrderDateKey         INT            NOT NULL,
    OrderTimeKey         SMALLINT       NOT NULL,
    SubscriberKey        INT            NOT NULL,   -- версія абонента на дату замовлення (SCD2)
    SubscriberID         INT            NOT NULL,   -- бізнес-ключ: для Distinct Count, незалежно від версій SCD2
    MovieKey             INT            NOT NULL,
    OrderStatusKey       SMALLINT       NOT NULL,
    OrdersCount          INT            NOT NULL CONSTRAINT DF_FactOrders_Count DEFAULT (1),
    ListPrice            DECIMAL(10,2)  NOT NULL,   -- прайсова ціна фільму
    PriceCharged         DECIMAL(10,2)  NOT NULL,   -- фактична ціна замовлення
    DiscountAmount       DECIMAL(10,2)  NOT NULL,   -- знижка = ListPrice - PriceCharged
    NetRevenue           DECIMAL(10,2)  NOT NULL,   -- дохід: PriceCharged лише для Completed
    WatchProgressPercent INT            NOT NULL,
    InsertBatchID        INT            NOT NULL,
    CONSTRAINT PK_FactMovieOrders PRIMARY KEY NONCLUSTERED (OrderID)
);
GO

-- Факт 2. Місячні рахунки (оновлюється: змінюються PaidAmount, статус)
CREATE TABLE dbo.FactInvoices (
    InvoiceID         BIGINT         NOT NULL,      -- вироджений вимір
    BillingMonthKey   INT            NOT NULL,      -- перший день розрахункового місяця
    IssueDateKey      INT            NOT NULL,
    DueDateKey        INT            NOT NULL,
    SubscriberKey     INT            NOT NULL,
    SubscriberID      INT            NOT NULL,      -- бізнес-ключ для Distinct Count
    InvoiceStatusKey  SMALLINT       NOT NULL,
    InvoicesCount     INT            NOT NULL CONSTRAINT DF_FactInvoices_Count DEFAULT (1),
    ChannelsAmount    DECIMAL(10,2)  NOT NULL,
    MoviesAmount      DECIMAL(10,2)  NOT NULL,
    TotalAmount       DECIMAL(10,2)  NOT NULL,
    PaidAmount        DECIMAL(10,2)  NOT NULL,
    DebtAmount        DECIMAL(10,2)  NOT NULL,      -- TotalAmount - PaidAmount
    InsertBatchID     INT            NOT NULL,
    UpdateBatchID     INT            NULL,
    CONSTRAINT PK_FactInvoices PRIMARY KEY NONCLUSTERED (InvoiceID)
);
GO

-- Факт 3. Платежі
CREATE TABLE dbo.FactPayments (
    PaymentID         BIGINT         NOT NULL,      -- вироджений вимір
    PaymentDateKey    INT            NOT NULL,
    PaymentTimeKey    SMALLINT       NOT NULL,
    BillingMonthKey   INT            NOT NULL,      -- місяць нарахування оплаченого рахунку
    SubscriberKey     INT            NOT NULL,
    SubscriberID      INT            NOT NULL,      -- бізнес-ключ для Distinct Count
    PaymentMethodKey  SMALLINT       NOT NULL,
    InvoiceID         BIGINT         NOT NULL,      -- вироджений вимір
    PaymentsCount     INT            NOT NULL CONSTRAINT DF_FactPayments_Count DEFAULT (1),
    Amount            DECIMAL(10,2)  NOT NULL,
    DaysFromIssue     INT            NOT NULL,      -- через скільки днів після виставлення рахунку
    InsertBatchID     INT            NOT NULL,
    CONSTRAINT PK_FactPayments PRIMARY KEY NONCLUSTERED (PaymentID)
);
GO

-- Факт 4. Події підключення каналів (+1 підключення, -1 відключення)
CREATE TABLE dbo.FactSubscriptionEvents (
    SubscriptionID       BIGINT         NOT NULL,   -- вироджений вимір
    EventTypeKey         SMALLINT       NOT NULL,   -- 1 = підключення, 2 = відключення
    EventDateKey         INT            NOT NULL,
    SubscriberKey        INT            NOT NULL,
    SubscriberID         INT            NOT NULL,   -- бізнес-ключ для Distinct Count
    ChannelKey           INT            NOT NULL,
    EventsCount          INT            NOT NULL CONSTRAINT DF_FactSubEv_Count DEFAULT (1),
    ConnectionDelta      INT            NOT NULL,   -- +1 / -1: накопичення дає кількість активних підключень
    MonthlyPrice         DECIMAL(10,2)  NOT NULL,   -- погоджена місячна ціна підключення
    MonthlyRevenueDelta  DECIMAL(10,2)  NOT NULL,   -- ±MonthlyPrice: накопичення дає місячний регулярний дохід
    ActiveDays           INT            NOT NULL CONSTRAINT DF_FactSubEv_Days DEFAULT (0), -- лише для відключень
    InsertBatchID        INT            NOT NULL,
    CONSTRAINT PK_FactSubscriptionEvents PRIMARY KEY NONCLUSTERED (SubscriptionID, EventTypeKey)
);
GO

-- Факт 5. Події абонентської бази (+1 укладення договору, -1 розірвання)
CREATE TABLE dbo.FactSubscriberEvents (
    SubscriberID     INT       NOT NULL,            -- вироджений вимір
    EventTypeKey     SMALLINT  NOT NULL,            -- 3 = укладення, 4 = розірвання
    EventDateKey     INT       NOT NULL,
    SubscriberKey    INT       NOT NULL,
    EventsCount      INT       NOT NULL CONSTRAINT DF_FactSubscriberEv_Count DEFAULT (1),
    SubscriberDelta  INT       NOT NULL,            -- +1 / -1: накопичення дає розмір бази
    InsertBatchID    INT       NOT NULL,
    CONSTRAINT PK_FactSubscriberEvents PRIMARY KEY NONCLUSTERED (SubscriberID, EventTypeKey)
);
GO