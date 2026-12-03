USE CableTV_OLTP;
GO

-- Індекси для таблиці абонентів (динаміка бази та сегментація)
CREATE NONCLUSTERED INDEX IX_Subscribers_City_Status
    ON dbo.Subscribers (City, AccountStatus)
    INCLUDE (ContractDate, TerminationDate, Balance);

CREATE NONCLUSTERED INDEX IX_Subscribers_ContractDate
    ON dbo.Subscribers (ContractDate)
    INCLUDE (TerminationDate, AccountStatus, City);

-- Індекси для підключень каналів (аналіз популярності каналів та абонплат)
CREATE NONCLUSTERED INDEX IX_SubscriberChannels_SubscriberID
    ON dbo.SubscriberChannels (SubscriberID, SubscriptionStatus)
    INCLUDE (ChannelID, ConnectedDate, DisconnectedDate, AgreedMonthlyPrice);

CREATE NONCLUSTERED INDEX IX_SubscriberChannels_ChannelID
    ON dbo.SubscriberChannels (ChannelID, SubscriptionStatus)
    INCLUDE (ConnectedDate, DisconnectedDate);

-- Індекси для замовлень фільмів (основна таблиця 1 000 000+ рядків)
CREATE NONCLUSTERED INDEX IX_MovieOrders_OrderDateTime
    ON dbo.MovieOrders (OrderDateTime)
    INCLUDE (SubscriberID, MovieID, PriceCharged, OrderStatus);

CREATE NONCLUSTERED INDEX IX_MovieOrders_MovieID
    ON dbo.MovieOrders (MovieID, OrderStatus)
    INCLUDE (PriceCharged, WatchProgressPercent);

CREATE NONCLUSTERED INDEX IX_MovieOrders_SubscriberID
    ON dbo.MovieOrders (SubscriberID)
    INCLUDE (MovieID, OrderDateTime, PriceCharged);

-- Індекси для рахунків та платежів (фінансовий звіт за місяць)
CREATE NONCLUSTERED INDEX IX_Invoices_Period_Status
    ON dbo.Invoices (BillingYear, BillingMonth, InvoiceStatus)
    INCLUDE (SubscriberID, ChannelsAmount, MoviesAmount, PaidAmount);

CREATE NONCLUSTERED INDEX IX_Payments_PaymentDateTime
    ON dbo.Payments (PaymentDateTime)
    INCLUDE (InvoiceID, SubscriberID, Amount, PaymentMethod);
GO