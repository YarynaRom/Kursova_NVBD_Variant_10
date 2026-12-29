/* ============================================================
   CREATE_CONSTRAINTS.sql
   UNIQUE, CHECK, FOREIGN KEY
   Нове порівняно з першою версією:
   - CK_Invoices_PaidLeTotal: оплачено не більше, ніж виставлено
   - CK_SubChannels_StatusDates: статус підключення узгоджений з датою відключення
   - CK_Subscribers_BirthDate: без GETDATE() (детермінований)
   ============================================================ */
USE CableTV_OLTP;
GO

-- ================= UNIQUE =================
ALTER TABLE dbo.ChannelGroups
    ADD CONSTRAINT UQ_ChannelGroups_GroupName UNIQUE (GroupName);

ALTER TABLE dbo.Channels
    ADD CONSTRAINT UQ_Channels_ChannelName   UNIQUE (ChannelName),
        CONSTRAINT UQ_Channels_ChannelNumber UNIQUE (ChannelNumber);

ALTER TABLE dbo.Subscribers
    ADD CONSTRAINT UQ_Subscribers_AccountNumber UNIQUE (AccountNumber),
        CONSTRAINT UQ_Subscribers_Phone         UNIQUE (Phone);

ALTER TABLE dbo.Genres
    ADD CONSTRAINT UQ_Genres_GenreName UNIQUE (GenreName);

ALTER TABLE dbo.Invoices
    ADD CONSTRAINT UQ_Invoices_SubscriberPeriod UNIQUE (SubscriberID, BillingYear, BillingMonth);

ALTER TABLE dbo.Payments
    ADD CONSTRAINT UQ_Payments_TransactionCode UNIQUE (TransactionCode);
GO

-- ================= CHECK =================
ALTER TABLE dbo.ChannelGroups
    ADD CONSTRAINT CK_ChannelGroups_BasePrice CHECK (BaseMonthlyPrice >= 0);

ALTER TABLE dbo.Channels
    ADD CONSTRAINT CK_Channels_Number     CHECK (ChannelNumber > 0),
        CONSTRAINT CK_Channels_Resolution CHECK (Resolution IN ('SD', 'HD', '4K')),
        CONSTRAINT CK_Channels_Price      CHECK (MonthlyPrice >= 0);

ALTER TABLE dbo.Subscribers
    ADD CONSTRAINT CK_Subscribers_BirthDate   CHECK (BirthDate >= '1920-01-01' AND BirthDate <= '2008-12-31'),
        CONSTRAINT CK_Subscribers_Termination CHECK (TerminationDate IS NULL OR TerminationDate >= ContractDate),
        CONSTRAINT CK_Subscribers_Status      CHECK (AccountStatus IN ('Active', 'Suspended', 'Disconnected'));

ALTER TABLE dbo.SubscriberChannels
    ADD CONSTRAINT CK_SubChannels_Dates       CHECK (DisconnectedDate IS NULL OR DisconnectedDate >= ConnectedDate),
        CONSTRAINT CK_SubChannels_Price       CHECK (AgreedMonthlyPrice >= 0),
        CONSTRAINT CK_SubChannels_Status      CHECK (SubscriptionStatus IN ('Active', 'Cancelled')),
        CONSTRAINT CK_SubChannels_StatusDates CHECK (
              (SubscriptionStatus = 'Active'    AND DisconnectedDate IS NULL)
           OR (SubscriptionStatus = 'Cancelled' AND DisconnectedDate IS NOT NULL));

ALTER TABLE dbo.Movies
    ADD CONSTRAINT CK_Movies_ReleaseYear CHECK (ReleaseYear BETWEEN 1900 AND 2030),
        CONSTRAINT CK_Movies_Duration    CHECK (DurationMinutes > 0),
        CONSTRAINT CK_Movies_AgeRating   CHECK (AgeRating IN ('0+', '6+', '12+', '16+', '18+')),
        CONSTRAINT CK_Movies_IMDb        CHECK (IMDbRating BETWEEN 0.0 AND 10.0),
        CONSTRAINT CK_Movies_Price       CHECK (RentalPrice >= 0);

ALTER TABLE dbo.MovieOrders
    ADD CONSTRAINT CK_MovieOrders_Price    CHECK (PriceCharged >= 0),
        CONSTRAINT CK_MovieOrders_Progress CHECK (WatchProgressPercent BETWEEN 0 AND 100),
        CONSTRAINT CK_MovieOrders_Status   CHECK (OrderStatus IN ('Completed', 'Cancelled', 'Refunded'));

ALTER TABLE dbo.Invoices
    ADD CONSTRAINT CK_Invoices_Year      CHECK (BillingYear BETWEEN 2015 AND 2030),
        CONSTRAINT CK_Invoices_Month     CHECK (BillingMonth BETWEEN 1 AND 12),
        CONSTRAINT CK_Invoices_DueDate   CHECK (DueDate >= IssueDate),
        CONSTRAINT CK_Invoices_Amounts   CHECK (ChannelsAmount >= 0 AND MoviesAmount >= 0 AND PaidAmount >= 0),
        CONSTRAINT CK_Invoices_PaidLeTotal CHECK (PaidAmount <= ChannelsAmount + MoviesAmount),
        CONSTRAINT CK_Invoices_Status    CHECK (InvoiceStatus IN ('Unpaid', 'PartiallyPaid', 'Paid', 'Overdue'));

ALTER TABLE dbo.Payments
    ADD CONSTRAINT CK_Payments_Amount CHECK (Amount > 0),
        CONSTRAINT CK_Payments_Method CHECK (PaymentMethod IN ('Card', 'BankTransfer', 'Terminal', 'ApplePay', 'GooglePay'));
GO

-- ================= FOREIGN KEY =================
ALTER TABLE dbo.Channels
    ADD CONSTRAINT FK_Channels_ChannelGroups FOREIGN KEY (GroupID)
        REFERENCES dbo.ChannelGroups (GroupID);

ALTER TABLE dbo.SubscriberChannels
    ADD CONSTRAINT FK_SubscriberChannels_Subscribers FOREIGN KEY (SubscriberID)
        REFERENCES dbo.Subscribers (SubscriberID),
        CONSTRAINT FK_SubscriberChannels_Channels FOREIGN KEY (ChannelID)
        REFERENCES dbo.Channels (ChannelID);

ALTER TABLE dbo.Movies
    ADD CONSTRAINT FK_Movies_Genres FOREIGN KEY (GenreID)
        REFERENCES dbo.Genres (GenreID);

ALTER TABLE dbo.MovieOrders
    ADD CONSTRAINT FK_MovieOrders_Subscribers FOREIGN KEY (SubscriberID)
        REFERENCES dbo.Subscribers (SubscriberID),
        CONSTRAINT FK_MovieOrders_Movies FOREIGN KEY (MovieID)
        REFERENCES dbo.Movies (MovieID);

ALTER TABLE dbo.Invoices
    ADD CONSTRAINT FK_Invoices_Subscribers FOREIGN KEY (SubscriberID)
        REFERENCES dbo.Subscribers (SubscriberID);

ALTER TABLE dbo.Payments
    ADD CONSTRAINT FK_Payments_Invoices FOREIGN KEY (InvoiceID)
        REFERENCES dbo.Invoices (InvoiceID),
        CONSTRAINT FK_Payments_Subscribers FOREIGN KEY (SubscriberID)
        REFERENCES dbo.Subscribers (SubscriberID);
GO