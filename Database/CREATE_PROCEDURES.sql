/* ============================================================
   CREATE_PROCEDURES.sql
   Функції та збережені процедури
   Зміни порівняно з першою версією:
   - fn_GetSubscriberAgeCategory приймає дату, на яку рахується вік
   - usp_OrderMovie перевіряє абонента й не містить недосяжного коду
   - usp_GenerateMonthlyInvoices перевіряє параметри й повертає кількість рахунків
   - нова usp_MarkOverdueInvoices (виставляє статус Overdue)
   ============================================================ */
USE CableTV_OLTP;
GO

-- 1. Поточна щомісячна абонплата абонента за активні канали
CREATE OR ALTER FUNCTION dbo.fn_GetSubscriberMonthlyFee (@SubscriberID INT)
RETURNS DECIMAL(10,2)
AS
BEGIN
    DECLARE @TotalFee DECIMAL(10,2);

    SELECT @TotalFee = ISNULL(SUM(AgreedMonthlyPrice), 0.00)
    FROM dbo.SubscriberChannels
    WHERE SubscriberID = @SubscriberID
      AND SubscriptionStatus = 'Active';

    RETURN @TotalFee;
END;
GO

-- 2. Вікова категорія абонента на вказану дату (для сегментації)
CREATE OR ALTER FUNCTION dbo.fn_GetSubscriberAgeCategory (@BirthDate DATE, @AsOfDate DATE)
RETURNS NVARCHAR(40)
AS
BEGIN
    DECLARE @Age INT = DATEDIFF(YEAR, @BirthDate, @AsOfDate)
        - CASE WHEN DATEADD(YEAR, DATEDIFF(YEAR, @BirthDate, @AsOfDate), @BirthDate) > @AsOfDate
               THEN 1 ELSE 0 END;

    RETURN CASE
        WHEN @Age < 25             THEN N'Молодь (до 25 років)'
        WHEN @Age BETWEEN 25 AND 44 THEN N'Активний вік (25-44 роки)'
        WHEN @Age BETWEEN 45 AND 59 THEN N'Середній вік (45-59 років)'
        ELSE N'Старший вік (60+ років)'
    END;
END;
GO

-- 3. Оформлення замовлення кінофільму
CREATE OR ALTER PROCEDURE dbo.usp_OrderMovie
    @SubscriberID INT,
    @MovieID      INT,
    @NewOrderID   BIGINT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Price DECIMAL(10,2);
    DECLARE @Status VARCHAR(20);

    SELECT @Status = AccountStatus
    FROM dbo.Subscribers
    WHERE SubscriberID = @SubscriberID;

    IF @Status IS NULL
        THROW 50005, N'Абонента із вказаним ID не знайдено.', 1;

    IF @Status <> 'Active'
        THROW 50006, N'Замовлення фільмів дозволено лише абонентам зі статусом Active.', 1;

    SELECT @Price = RentalPrice
    FROM dbo.Movies
    WHERE MovieID = @MovieID;

    IF @Price IS NULL
        THROW 50002, N'Кінофільм із вказаним ID не знайдено.', 1;

    INSERT INTO dbo.MovieOrders (SubscriberID, MovieID, OrderDateTime, PriceCharged, WatchProgressPercent, OrderStatus)
    VALUES (@SubscriberID, @MovieID, SYSDATETIME(), @Price, 0, 'Completed');

    SET @NewOrderID = SCOPE_IDENTITY();
END;
GO

-- 4. Щомісячне формування рахунків.
--    Бізнес-правило: за канал нараховується ПОВНА місячна ціна
--    за кожен місяць, у якому підключення діяло хоча б один день.
CREATE OR ALTER PROCEDURE dbo.usp_GenerateMonthlyInvoices
    @BillingYear  INT,
    @BillingMonth TINYINT
AS
BEGIN
    SET NOCOUNT ON;

    IF @BillingMonth NOT BETWEEN 1 AND 12
        THROW 50007, N'Місяць має бути в діапазоні 1-12.', 1;

    DECLARE @PeriodStart DATE = DATEFROMPARTS(@BillingYear, @BillingMonth, 1);
    DECLARE @PeriodEnd   DATE = EOMONTH(@PeriodStart);
    DECLARE @IssueDate   DATE = DATEADD(DAY, 1, @PeriodEnd);
    DECLARE @DueDate     DATE = DATEADD(DAY, 15, @IssueDate);

    INSERT INTO dbo.Invoices (
        SubscriberID, BillingYear, BillingMonth, IssueDate, DueDate,
        ChannelsAmount, MoviesAmount, PaidAmount, InvoiceStatus
    )
    SELECT
        s.SubscriberID,
        @BillingYear,
        @BillingMonth,
        @IssueDate,
        @DueDate,
        ISNULL(ch.ChannelsSum, 0.00),
        ISNULL(mv.MoviesSum, 0.00),
        0.00,
        'Unpaid'
    FROM dbo.Subscribers s
    OUTER APPLY (
        SELECT SUM(sc.AgreedMonthlyPrice) AS ChannelsSum
        FROM dbo.SubscriberChannels sc
        WHERE sc.SubscriberID = s.SubscriberID
          AND sc.ConnectedDate <= @PeriodEnd
          AND (sc.DisconnectedDate IS NULL OR sc.DisconnectedDate >= @PeriodStart)
    ) ch
    OUTER APPLY (
        SELECT SUM(mo.PriceCharged) AS MoviesSum
        FROM dbo.MovieOrders mo
        WHERE mo.SubscriberID = s.SubscriberID
          AND mo.OrderStatus = 'Completed'
          AND mo.OrderDateTime >= CAST(@PeriodStart AS DATETIME2(0))
          AND mo.OrderDateTime <  DATEADD(DAY, 1, CAST(@PeriodEnd AS DATETIME2(0)))
    ) mv
    WHERE s.ContractDate <= @PeriodEnd
      AND (s.TerminationDate IS NULL OR s.TerminationDate >= @PeriodStart)
      AND ISNULL(ch.ChannelsSum, 0) + ISNULL(mv.MoviesSum, 0) > 0
      AND NOT EXISTS (
          SELECT 1
          FROM dbo.Invoices inv
          WHERE inv.SubscriberID = s.SubscriberID
            AND inv.BillingYear  = @BillingYear
            AND inv.BillingMonth = @BillingMonth
      );

    SELECT @@ROWCOUNT AS InvoicesCreated;
END;
GO

-- 5. Позначення прострочених рахунків (запускати щодня, напр. через SQL Agent)
CREATE OR ALTER PROCEDURE dbo.usp_MarkOverdueInvoices
    @AsOfDate DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SET @AsOfDate = ISNULL(@AsOfDate, CAST(GETDATE() AS DATE));

    UPDATE dbo.Invoices
    SET InvoiceStatus = 'Overdue'
    WHERE DueDate < @AsOfDate
      AND InvoiceStatus IN ('Unpaid', 'PartiallyPaid');

    SELECT @@ROWCOUNT AS InvoicesMarkedOverdue;
END;
GO

-- 6. Рейтинг популярності фільмів в OLTP (для порівняння швидкодії OLTP vs OLAP)
CREATE OR ALTER PROCEDURE dbo.usp_GetMoviePopularityOLTP
    @StartDate DATE,
    @EndDate   DATE,
    @TopN      INT = 20
AS
BEGIN
    SET NOCOUNT ON;

    SELECT TOP (@TopN)
        m.MovieID,
        m.Title,
        g.GenreName,
        m.ReleaseYear,
        m.IMDbRating,
        COUNT(mo.OrderID)                                        AS TotalOrders,
        COUNT(DISTINCT mo.SubscriberID)                          AS UniqueSubscribers,
        SUM(mo.PriceCharged)                                     AS TotalRevenue,
        AVG(CAST(mo.WatchProgressPercent AS DECIMAL(5,2)))       AS AvgWatchPercent
    FROM dbo.MovieOrders mo
    INNER JOIN dbo.Movies m ON m.MovieID = mo.MovieID
    INNER JOIN dbo.Genres g ON g.GenreID = m.GenreID
    WHERE mo.OrderStatus = 'Completed'
      AND mo.OrderDateTime >= CAST(@StartDate AS DATETIME2(0))
      AND mo.OrderDateTime <  DATEADD(DAY, 1, CAST(@EndDate AS DATETIME2(0)))
    GROUP BY m.MovieID, m.Title, g.GenreName, m.ReleaseYear, m.IMDbRating
    ORDER BY TotalOrders DESC, TotalRevenue DESC;
END;
GO