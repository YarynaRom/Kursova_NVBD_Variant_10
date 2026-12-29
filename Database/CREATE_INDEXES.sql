/* ============================================================
   CREATE_INDEXES.sql
   Некластеризовані індекси OLTP-бази
   Нове порівняно з першою версією:
   - індекси на зовнішніх ключах (Payments, Channels, Movies)
   - OrderStatus додано в IX_MovieOrders_SubscriberID (білінг без key lookup)
   - відфільтрований UNIQUE-індекс: один активний підпис на канал
   ============================================================ */
USE CableTV_OLTP;
GO

-- ---------- Subscribers ----------
CREATE NONCLUSTERED INDEX IX_Subscribers_City_Status
    ON dbo.Subscribers (City, AccountStatus)
    INCLUDE (ContractDate, TerminationDate);

CREATE NONCLUSTERED INDEX IX_Subscribers_ContractDate
    ON dbo.Subscribers (ContractDate)
    INCLUDE (TerminationDate, AccountStatus, City);

-- ---------- Channels / Movies (FK) ----------
CREATE NONCLUSTERED INDEX IX_Channels_GroupID ON dbo.Channels (GroupID);
CREATE NONCLUSTERED INDEX IX_Movies_GenreID   ON dbo.Movies (GenreID);

-- ---------- SubscriberChannels ----------
CREATE NONCLUSTERED INDEX IX_SubscriberChannels_SubscriberID
    ON dbo.SubscriberChannels (SubscriberID, SubscriptionStatus)
    INCLUDE (ChannelID, ConnectedDate, DisconnectedDate, AgreedMonthlyPrice);

CREATE NONCLUSTERED INDEX IX_SubscriberChannels_ChannelID
    ON dbo.SubscriberChannels (ChannelID, SubscriptionStatus)
    INCLUDE (ConnectedDate, DisconnectedDate);

-- Бізнес-правило: абонент не може мати два АКТИВНІ підключення одного каналу
CREATE UNIQUE NONCLUSTERED INDEX UX_SubscriberChannels_ActiveOnce
    ON dbo.SubscriberChannels (SubscriberID, ChannelID)
    WHERE SubscriptionStatus = 'Active';

-- ---------- MovieOrders (1 000 000+ рядків) ----------
CREATE NONCLUSTERED INDEX IX_MovieOrders_OrderDateTime
    ON dbo.MovieOrders (OrderDateTime)
    INCLUDE (SubscriberID, MovieID, PriceCharged, OrderStatus);

CREATE NONCLUSTERED INDEX IX_MovieOrders_MovieID
    ON dbo.MovieOrders (MovieID, OrderStatus)
    INCLUDE (PriceCharged, WatchProgressPercent);

CREATE NONCLUSTERED INDEX IX_MovieOrders_SubscriberID
    ON dbo.MovieOrders (SubscriberID, OrderStatus)
    INCLUDE (MovieID, OrderDateTime, PriceCharged);

-- ---------- Invoices ----------
CREATE NONCLUSTERED INDEX IX_Invoices_Period_Status
    ON dbo.Invoices (BillingYear, BillingMonth, InvoiceStatus)
    INCLUDE (SubscriberID, ChannelsAmount, MoviesAmount, PaidAmount);

-- ---------- Payments ----------
CREATE NONCLUSTERED INDEX IX_Payments_PaymentDateTime
    ON dbo.Payments (PaymentDateTime)
    INCLUDE (InvoiceID, SubscriberID, Amount, PaymentMethod);

CREATE NONCLUSTERED INDEX IX_Payments_InvoiceID
    ON dbo.Payments (InvoiceID)
    INCLUDE (Amount, PaymentDateTime);

CREATE NONCLUSTERED INDEX IX_Payments_SubscriberID
    ON dbo.Payments (SubscriberID);
GO