USE CableTV_OLTP;
GO

-- 1. Функція розрахунку поточної щомісячної абонплати абонента за канали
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

-- 2. Функція визначення вікової категорії абонента (для сегментації споживачів)
CREATE OR ALTER FUNCTION dbo.fn_GetSubscriberAgeCategory (@BirthDate DATE)
RETURNS NVARCHAR(40)
AS
BEGIN
    DECLARE @Age INT = DATEDIFF(YEAR, @BirthDate, GETDATE())
        - CASE WHEN MONTH(@BirthDate) > MONTH(GETDATE()) 
                 OR (MONTH(@BirthDate) = MONTH(GETDATE()) AND DAY(@BirthDate) > DAY(GETDATE())) 
               THEN 1 ELSE 0 END;

    RETURN CASE
        WHEN @Age < 25 THEN N'Молодь (до 25 років)'
        WHEN @Age BETWEEN 25 AND 44 THEN N'Активний вік (25-44 роки)'
        WHEN @Age BETWEEN 45 AND 59 THEN N'Середній вік (45-59 років)'
        ELSE N'Старший вік (60+ років)'
    END;
END;
GO

-- 3. Збережена процедура оформлення замовлення кінофільму
CREATE OR ALTER PROCEDURE dbo.usp_OrderMovie
    @SubscriberID INT,
    @MovieID INT,
    @NewOrderID BIGINT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Price DECIMAL(10,2);

    SELECT @Price = RentalPrice
    FROM dbo.Movies
    WHERE MovieID = @MovieID;

    IF @Price IS NULL
    BEGIN
        THROW 50002, N'Кінофільм із вказаним ID не знайдено.', 1;
        RETURN;
    END

    INSERT INTO dbo.MovieOrders (SubscriberID, MovieID, OrderDateTime, PriceCharged, WatchProgressPercent, OrderStatus)
    VALUES (@SubscriberID, @MovieID, SYSDATETIME(), @Price, 0, 'Completed');

    SET @NewOrderID = SCOPE_IDENTITY();
END;
GO

-- 4. Збережена процедура формування щомісячних рахунків для всіх активних абонентів
CREATE OR ALTER PROCEDURE dbo.usp_GenerateMonthlyInvoices
    @BillingYear INT,
    @BillingMonth TINYINT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @PeriodStart DATE = DATEFROMPARTS(@BillingYear, @BillingMonth, 1);
    DECLARE @PeriodEnd DATE = EOMONTH(@PeriodStart);
    DECLARE @IssueDate DATE = DATEADD(DAY, 1, @PeriodEnd);
    DECLARE @DueDate DATE = DATEADD(DAY, 15, @IssueDate);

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
        ISNULL(ch.ChannelsSum, 0.00) AS ChannelsAmount,
        ISNULL(mv.MoviesSum, 0.00) AS MoviesAmount,
        0.00 AS PaidAmount,
        'Unpaid' AS InvoiceStatus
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
          AND mo.OrderDateTime < DATEADD(DAY, 1, CAST(@PeriodEnd AS DATETIME2(0)))
    ) mv
    WHERE s.ContractDate <= @PeriodEnd
      AND (s.TerminationDate IS NULL OR s.TerminationDate >= @PeriodStart)
      AND (ISNULL(ch.ChannelsSum, 0) + ISNULL(mv.MoviesSum, 0)) > 0
      AND NOT EXISTS (
          SELECT 1
          FROM dbo.Invoices inv
          WHERE inv.SubscriberID = s.SubscriberID
            AND inv.BillingYear = @BillingYear
            AND inv.BillingMonth = @BillingMonth
      );
END;
GO

-- 5. Аналітична процедура рейтингу популярності фільмів (для тесту швидкодії OLTP vs OLAP)
CREATE OR ALTER PROCEDURE dbo.usp_GetMoviePopularityOLTP
    @StartDate DATE,
    @EndDate DATE,
    @TopN INT = 20
AS
BEGIN
    SET NOCOUNT ON;

    SELECT TOP (@TopN)
        m.MovieID,
        m.Title,
        g.GenreName,
        m.ReleaseYear,
        m.IMDbRating,
        COUNT(mo.OrderID) AS TotalOrders,
        COUNT(DISTINCT mo.SubscriberID) AS UniqueSubscribers,
        SUM(mo.PriceCharged) AS TotalRevenue,
        AVG(CAST(mo.WatchProgressPercent AS DECIMAL(5,2))) AS AvgWatchPercent
    FROM dbo.MovieOrders mo
    INNER JOIN dbo.Movies m ON mo.MovieID = m.MovieID
    INNER JOIN dbo.Genres g ON m.GenreID = g.GenreID
    WHERE mo.OrderStatus = 'Completed'
      AND mo.OrderDateTime >= CAST(@StartDate AS DATETIME2(0))
      AND mo.OrderDateTime < DATEADD(DAY, 1, CAST(@EndDate AS DATETIME2(0)))
    GROUP BY m.MovieID, m.Title, g.GenreName, m.ReleaseYear, m.IMDbRating
    ORDER BY TotalOrders DESC, TotalRevenue DESC;
END;
GO