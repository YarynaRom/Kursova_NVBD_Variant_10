/* ============================================================
   CREATE_TABLES.sql
   Таблиці OLTP-бази CableTV_OLTP
   Зміни порівняно з першою версією:
   - з Subscribers видалено похідне поле Balance (борг рахується з Invoices)
   ============================================================ */
USE CableTV_OLTP;
GO

-- 1. Групи каналів
CREATE TABLE dbo.ChannelGroups (
    GroupID           INT IDENTITY(1,1) NOT NULL,
    GroupName         NVARCHAR(100)     NOT NULL,
    Description       NVARCHAR(500)     NULL,
    BaseMonthlyPrice  DECIMAL(10,2)     NOT NULL,
    CONSTRAINT PK_ChannelGroups PRIMARY KEY CLUSTERED (GroupID)
);
GO

-- 2. Телеканали
CREATE TABLE dbo.Channels (
    ChannelID      INT IDENTITY(1,1) NOT NULL,
    GroupID        INT               NOT NULL,
    ChannelName    NVARCHAR(150)     NOT NULL,
    ChannelNumber  INT               NOT NULL,
    Language       NVARCHAR(50)      NOT NULL,
    Resolution     VARCHAR(10)       NOT NULL,
    MonthlyPrice   DECIMAL(10,2)     NOT NULL,
    IsActive       BIT               NOT NULL CONSTRAINT DF_Channels_IsActive DEFAULT (1),
    CONSTRAINT PK_Channels PRIMARY KEY CLUSTERED (ChannelID)
);
GO

-- 3. Абоненти (мін. 100 000 записів)
CREATE TABLE dbo.Subscribers (
    SubscriberID     INT IDENTITY(1,1) NOT NULL,
    AccountNumber    VARCHAR(20)       NOT NULL,
    LastName         NVARCHAR(100)     NOT NULL,
    FirstName        NVARCHAR(100)     NOT NULL,
    MiddleName       NVARCHAR(100)     NULL,
    BirthDate        DATE              NOT NULL,
    Phone            VARCHAR(20)       NOT NULL,
    Email            VARCHAR(150)      NULL,
    City             NVARCHAR(100)     NOT NULL,
    District         NVARCHAR(100)     NOT NULL,
    StreetAddress    NVARCHAR(250)     NOT NULL,
    ContractDate     DATE              NOT NULL,
    TerminationDate  DATE              NULL,
    AccountStatus    VARCHAR(20)       NOT NULL CONSTRAINT DF_Subscribers_Status DEFAULT ('Active'),
    CONSTRAINT PK_Subscribers PRIMARY KEY CLUSTERED (SubscriberID)
);
GO

-- 4. Підключення каналів абонентами (історія підписок)
CREATE TABLE dbo.SubscriberChannels (
    SubscriptionID      BIGINT IDENTITY(1,1) NOT NULL,
    SubscriberID        INT                  NOT NULL,
    ChannelID           INT                  NOT NULL,
    ConnectedDate       DATE                 NOT NULL,
    DisconnectedDate    DATE                 NULL,
    AgreedMonthlyPrice  DECIMAL(10,2)        NOT NULL,
    SubscriptionStatus  VARCHAR(20)          NOT NULL CONSTRAINT DF_SubChannels_Status DEFAULT ('Active'),
    CONSTRAINT PK_SubscriberChannels PRIMARY KEY CLUSTERED (SubscriptionID)
);
GO

-- 5. Жанри кінофільмів
CREATE TABLE dbo.Genres (
    GenreID    INT IDENTITY(1,1) NOT NULL,
    GenreName  NVARCHAR(100)     NOT NULL,
    CONSTRAINT PK_Genres PRIMARY KEY CLUSTERED (GenreID)
);
GO

-- 6. Кінофільми (каталог VOD/PPV)
CREATE TABLE dbo.Movies (
    MovieID          INT IDENTITY(1,1) NOT NULL,
    GenreID          INT               NOT NULL,
    Title            NVARCHAR(250)     NOT NULL,
    ReleaseYear      INT               NOT NULL,
    DurationMinutes  INT               NOT NULL,
    Country          NVARCHAR(100)     NOT NULL,
    AgeRating        VARCHAR(10)       NOT NULL,
    IMDbRating       DECIMAL(3,1)      NOT NULL,
    RentalPrice      DECIMAL(10,2)     NOT NULL,
    AddedDate        DATE              NOT NULL,
    CONSTRAINT PK_Movies PRIMARY KEY CLUSTERED (MovieID)
);
GO

-- 7. Замовлення кінофільмів (мін. 1 000 000 записів)
CREATE TABLE dbo.MovieOrders (
    OrderID               BIGINT IDENTITY(1,1) NOT NULL,
    SubscriberID          INT                  NOT NULL,
    MovieID               INT                  NOT NULL,
    OrderDateTime         DATETIME2(0)         NOT NULL,
    PriceCharged          DECIMAL(10,2)        NOT NULL,
    WatchProgressPercent  TINYINT              NOT NULL CONSTRAINT DF_MovieOrders_Progress DEFAULT (0),
    OrderStatus           VARCHAR(20)          NOT NULL CONSTRAINT DF_MovieOrders_Status DEFAULT ('Completed'),
    CONSTRAINT PK_MovieOrders PRIMARY KEY CLUSTERED (OrderID)
);
GO

-- 8. Рахунки абонентів (щомісячний білінг)
CREATE TABLE dbo.Invoices (
    InvoiceID       BIGINT IDENTITY(1,1) NOT NULL,
    SubscriberID    INT                  NOT NULL,
    BillingYear     INT                  NOT NULL,
    BillingMonth    TINYINT              NOT NULL,
    IssueDate       DATE                 NOT NULL,
    DueDate         DATE                 NOT NULL,
    ChannelsAmount  DECIMAL(10,2)        NOT NULL CONSTRAINT DF_Invoices_Channels DEFAULT (0.00),
    MoviesAmount    DECIMAL(10,2)        NOT NULL CONSTRAINT DF_Invoices_Movies   DEFAULT (0.00),
    TotalAmount     AS (ChannelsAmount + MoviesAmount) PERSISTED,
    PaidAmount      DECIMAL(10,2)        NOT NULL CONSTRAINT DF_Invoices_Paid     DEFAULT (0.00),
    InvoiceStatus   VARCHAR(20)          NOT NULL CONSTRAINT DF_Invoices_Status   DEFAULT ('Unpaid'),
    CONSTRAINT PK_Invoices PRIMARY KEY CLUSTERED (InvoiceID)
);
GO

-- 9. Платежі абонентів
-- SubscriberID тут - свідома денормалізація (залежить від InvoiceID):
-- спрощує факт-таблицю платежів у DW; узгодженість контролює тригер.
CREATE TABLE dbo.Payments (
    PaymentID        BIGINT IDENTITY(1,1) NOT NULL,
    InvoiceID        BIGINT               NOT NULL,
    SubscriberID     INT                  NOT NULL,
    PaymentDateTime  DATETIME2(0)         NOT NULL,
    Amount           DECIMAL(10,2)        NOT NULL,
    PaymentMethod    VARCHAR(30)          NOT NULL,
    TransactionCode  VARCHAR(50)          NOT NULL,
    CONSTRAINT PK_Payments PRIMARY KEY CLUSTERED (PaymentID)
);
GO